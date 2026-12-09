# Run BIOME4 or BIOMEDominance on the micro-F1 inputs (see README.md).
#
#   julia --project=. --threads=N utils/micro_f1/run_models_for_microf1.jl <biome4|dominance> <55km|1km>
#
# Reads  $MICROF1_DATA/climatologies/<scale>/{tas,pr,clt}_1981-2010.nc and soils_<scale>.nc
# Writes $MICROF1_DATA/runs/output_<model>_<scale>_1981-2010.nc
# MICROF1_DATA defaults to utils/micro_f1/data.

using Biome
using Rasters

const MODEL, SCALE = ARGS[1], ARGS[2]
const DATA = get(ENV, "MICROF1_DATA", joinpath(@__DIR__, "data"))
const CLIM = joinpath(DATA, "climatologies", SCALE)
const OUTDIR = mkpath(joinpath(DATA, "runs"))

model = MODEL == "biome4"    ? BIOME4Model() :
        MODEL == "dominance" ? BIOMEDominanceModel() :
        error("model must be biome4 or dominance")
SCALE in ("55km", "1km") || error("scale must be 55km or 1km")

# 1 km: Europe, cropped before reading (soils may cover a larger extent)
crop(r) = SCALE == "1km" ? view(r, X(-25 .. 60), Y(35 .. 72)) : r

# Float64 inputs, NaN -> missing
to_f64(r) = map(v -> (ismissing(v) || isnan(v)) ? missing : Float64(v), r)
load(file, name) = to_f64(read(crop(Raster(joinpath(CLIM, file); name=name, lazy=true))))

tas  = load("tas_1981-2010.nc", "tas")
pr   = load("pr_1981-2010.nc", "pr")
clt  = load("clt_1981-2010.nc", "clt")
ksat = load("soils_$SCALE.nc", "Ksat")
whc  = load("soils_$SCALE.nc", "whc")

# The model's clt input is % sunshine
sun = map(v -> ismissing(v) ? missing : 100 - v, clt)

# Soil lon can differ from the climate grid by ~1e-13°, which makes the model
# drop an edge column: give the soils the climate X/Y.
@assert size(ksat)[1:2] == size(tas)[1:2]
xy = dims(tas, (X, Y))
ksat = Raster(parent(ksat), (xy..., dims(ksat, Z)); name=:Ksat)
whc  = Raster(parent(whc),  (xy..., dims(whc,  Z)); name=:whc)

setup = ModelSetup(model; tas, pr, clt=sun, ksat, whc,
                   co2 = 378.3,   # 1981-2010 mean
                   pftlist = BIOME4.PFTClassification())

outfile = joinpath(OUTDIR, "output_$(MODEL)_$(SCALE)_1981-2010.nc")
t = @elapsed execute(setup; outfile)
@info "Done" outfile minutes = round(t / 60; digits=1)
