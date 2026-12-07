"""
Run BIOME4 and BIOMEDominance for the micro-F1 evaluation (Table 2 / Fig.).

Usage:
    julia --project=<Biome.jl> --threads=N utils/run_models_for_microf1.jl <model> <scale>
      model ∈ biome4 | dominance
      scale ∈ 55km   | 1km

55 km : global CHELSA 1981-2010 aggregated to 0.5° (720 × 360)
1 km  : CHELSA 1981-2010, cropped to Europe (lon -25..60, lat 35..72),
        same extent as the RESOLVE / GLCNMO 1 km ground truth.

In both datasets the variable called `sun` holds % CLOUD COVER
(July: Sahara ≈ 2–5 %, W Ireland ≈ 50 %); the model's `clt` input expects
% sunshine, so sunshine = 100 − x (fill -9999 kept).
"""

using Biome
using Rasters

const MODEL = ARGS[1]
const SCALE = ARGS[2]
const OUTDIR = get(ENV, "RUN_DIR", "/lud11/lechartr/kappa_statistics/runs_2026-11-27")
mkpath(OUTDIR)

model = MODEL == "biome4"    ? BIOME4Model() :
        MODEL == "dominance" ? BIOMEDominanceModel() :
        error("model must be biome4 or dominance")

# Inputs as written by utils/make_chelsa_climatologies.py (variables temp/prec/sun).
clim = get(ENV, "CLIM_DIR", "/lud11/lechartr/chapter2/input_data/climatologies/1981-2010")
if SCALE == "55km"
    tempfile = "$clim/55km/temp_1981-2010.nc"
    precfile = "$clim/55km/prec_1981-2010.nc"
    cltfile  = "$clim/55km/sun_1981-2010.nc"
    soilfile = "$clim/55km/soils_55km.nc"
    region   = nothing
elseif SCALE == "1km"
    tempfile = "$clim/1km/temp_1981-2010_new.nc"
    precfile = "$clim/1km/prec_1981-2010_new.nc"
    cltfile  = "$clim/1km/sun_1981-2010_new.nc"
    soilfile = get(ENV, "SOIL_1KM", "/lud11/lechartr/chapter2/input_data/soils_1km_on_tempgrid.nc")
    region   = (X(-25 .. 60), Y(35 .. 72))
else
    error("scale must be 55km or 1km")
end
outfile = joinpath(OUTDIR, "output_$(MODEL)_$(SCALE)_1981-2010.nc")

# Float64 so derived climate variables match `wetness` in determine_optimal_pft;
# NaN (fill in clt and at some coast/lake soil pixels) -> missing.
to_f64(r) = map(v -> (ismissing(v) || isnan(v)) ? missing : Float64(v), r)
load(file, name) = region === nothing ?
    to_f64(read(Raster(file; name=name, lazy=true))) :
    to_f64(read(view(Raster(file; name=name, lazy=true), region...)))   # crop before reading

@info "Loading inputs" MODEL SCALE
temp_raster = load(tempfile, "temp")
prec_raster = load(precfile, "prec")
cld_raster  = load(cltfile,  "sun")
ksat_raster = load(soilfile, "Ksat")
whc_raster  = load(soilfile, "whc")

sun_raster  = copy(cld_raster)
sun_raster .= ifelse.(coalesce.(cld_raster, -9999) .!= -9999,
                      100 .- coalesce.(cld_raster, -9999), -9999)
cld_raster = nothing; GC.gc()

# Soils are on the climate grid but lon can differ by ~1e-13°, which makes the
# model's internal crop drop an edge column -> give them the climate X/Y.
xy = dims(temp_raster, (X, Y))
@assert size(ksat_raster)[1:2] == size(temp_raster)[1:2]
ksat_raster = Raster(parent(ksat_raster), (xy..., dims(ksat_raster, Z)); name=:Ksat)
whc_raster  = Raster(parent(whc_raster),  (xy..., dims(whc_raster,  Z)); name=:whc)

@info "Grid" size(temp_raster) size(sun_raster) size(ksat_raster) Threads.nthreads()

setup = ModelSetup(model;
                   tas  = temp_raster,
                   pr   = prec_raster,
                   clt  = sun_raster,
                   ksat = ksat_raster,
                   whc  = whc_raster,
                   co2  = 378.3,          # 1981-2010 mean of decadal values (346.7, 361.4, 379.86)
                   pftlist = BIOME4.PFTClassification())

t = @elapsed execute(setup; outfile = outfile)
@info "Done" outfile minutes = round(t / 60; digits=1)
