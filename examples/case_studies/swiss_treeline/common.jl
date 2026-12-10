# Paths and input loading shared by the Swiss treeline scripts.
# All data lives under data/ next to this file, or under $SWISS_DATA.

using Rasters
import ArchGDAL, NCDatasets

const DATA = get(ENV, "SWISS_DATA", joinpath(@__DIR__, "data"))
const CHELSA_DIR = joinpath(DATA, "chelsa_ch_90m")

const TAS_NC  = joinpath(CHELSA_DIR, "CHELSA_HR_tas_highres_1981-2010.nc")
const PR_NC   = joinpath(CHELSA_DIR, "CHELSA_HR_pr_highres_1981-2010.nc")
const CLT_NC  = joinpath(CHELSA_DIR, "CHELSA_HR_clt_climatology_1981-2010_formatted.nc")
const WHC_NC  = joinpath(DATA, "whc_90m.nc")
const KSAT_NC = joinpath(DATA, "Ksat_90m.nc")
const DEM_90M = joinpath(DATA, "elevation_90m_switzerland.tif")   # calibration
const ELEV_NC = joinpath(DATA, "elevation_100m.nc")               # treeline evaluation, model grid
const TCD_NC  = joinpath(DATA, "TCD_2012_100m_remapped.nc")       # Copernicus TCD, model grid

const RUN_DIR      = joinpath(DATA, "runs")
const PARAM_NC     = joinpath(RUN_DIR, "output_parametrized.nc")
const UNPARAM_NC   = joinpath(RUN_DIR, "output_unparametrized.nc")
const TREELINE_DIR = joinpath(DATA, "treeline")
treeline_tif(nc) = replace(nc, ".nc" => "_treeline.tif")
const DEFAULT_PROXY = joinpath(TREELINE_DIR, "treeline_proxy_boundary_win20_stride8_tcd30_zmin1500.tif")   # main text

# Study window of the model run (held out from the calibration)
const WINDOW = (X(9.0 .. 9.5), Y(46.5 .. 47.0))

"""
    load_inputs(; window=nothing)

CHELSA-CH tas/pr/clt and 90 m soils as model inputs: tas K -> °C,
pr mm/day -> mm/month, clt (cloud fraction × 10) -> sunshine %.
"""
function load_inputs(; window=nothing)
    rd(path, name) = (r = Raster(path; name, lazy=true); read(isnothing(window) ? r : view(r, window...)))
    tas_raw, pr_raw, clt_raw = rd(TAS_NC, "tas"), rd(PR_NC, "pr"), rd(CLT_NC, "clt")
    ksat_raw, whc_raw = rd(KSAT_NC, "Ksat"), rd(WHC_NC, "whc")

    tas = map(v -> (ismissing(v) || v == -9999) ? v : v - 273.15f0, tas_raw)
    days_in_month = Float32[31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    pr = copy(pr_raw)
    for m in 1:12
        pr[:, :, m] = map(v -> (ismissing(v) || v == -9999) ? v : v * days_in_month[m], pr_raw[:, :, m])
    end
    clt = map(v -> (ismissing(v) || v == -9999) ? v : 100.0f0 - 10.0f0 * v, clt_raw)

    # The clt file runs south -> north, tas north -> south
    if !isapprox(collect(lookup(tas, Y)), collect(lookup(clt, Y)); atol=1e-6)
        clt = reverse(clt; dims=Y)
    end
    @assert isapprox(collect(lookup(tas, Y)), collect(lookup(clt, Y)); atol=1e-6) "clt and tas Y grids differ"
    @assert isapprox(collect(lookup(tas, X)), collect(lookup(clt, X)); atol=1e-6) "clt and tas X grids differ"

    ksat = resample(ksat_raw; to=tas)
    whc  = resample(whc_raw;  to=tas)
    return (; tas, pr, clt, ksat, whc)
end
