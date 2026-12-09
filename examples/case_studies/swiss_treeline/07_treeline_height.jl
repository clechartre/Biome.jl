"""
Treeline height of the parametrized and unparametrized runs: elevation of the
treeline pixels (all, and boundary only) on the EPSG:2056 elevation grid.

    julia --project=. 07_treeline_height.jl
"""

using Rasters
using GeoFormatTypes: EPSG
using Statistics
using StatsBase
using ImageMorphology
include("common.jl")

# -------------------- Inputs --------------------
treeline_param_tif   = treeline_tif(PARAM_NC)
treeline_unparam_tif = treeline_tif(UNPARAM_NC)
elev_nc              = ELEV_NC

# -------------------- Load --------------------
treeline_param   = Raster(treeline_param_tif;   lazy=false)
treeline_unparam = Raster(treeline_unparam_tif; lazy=false)
# Model outputs are stored with Y north→south; without this flip the masks land on
# mirrored pixels after resampling (treeline elevation sd ≈ 540 m instead of ≈ 75 m).
treeline_param   = reverse(treeline_param;   dims=2)
treeline_unparam = reverse(treeline_unparam; dims=2)
elev             = Raster(elev_nc;              lazy=false)

# -------------------- Align on same grid in meters --------------------
# Elevation defines the reference grid in EPSG:2056
elev = resample(elev; crs=EPSG(2056), method="bilinear")

# Snap treeline rasters onto EXACT same grid as elevation
treeline_param   = resample(treeline_param;   to=elev, method="near")
treeline_unparam = resample(treeline_unparam; to=elev, method="near")

@assert size(treeline_param) == size(treeline_unparam) == size(elev)

# -------------------- Helper: extract elevations under a mask --------------------
"""
Extract elevation values at pixels where treeline > 0.

If boundary_only=true, use only treeline boundary pixels (avoids thick-band bias).
"""
function treeline_elevations(treeline_r::Raster, elev_r::Raster; boundary_only::Bool=false)
    t = coalesce.(collect(treeline_r), 0)
    mask = t .> 0

    if boundary_only
        mask = mask .& .!erode(mask)
    end

    @assert any(mask) "Treeline mask is empty (no >0 pixels)."

    # Elevation values at treeline pixels
    ez = elev_r[mask]          # returns a vector-like collection
    ez = collect(skipmissing(ez))
    @assert !isempty(ez) "All treeline elevation values are missing."

    return Float64.(ez)
end

function summarize_heights(name::AbstractString, ez::Vector{Float64})
    println("\n--- $name ---")
    println("N treeline pixels = ", length(ez))
    println("Mean elevation (m)   = ", round(mean(ez), digits=2))
    println("Median elevation (m) = ", round(median(ez), digits=2))
    println("P10/P90 (m)          = ", round(quantile(ez, 0.10), digits=2), " / ", round(quantile(ez, 0.90), digits=2))
    println("P05/P95 (m)          = ", round(quantile(ez, 0.05), digits=2), " / ", round(quantile(ez, 0.95), digits=2))
end

# -------------------- Compute treeline heights --------------------
# Option A: use ALL treeline pixels
ez_param_all = treeline_elevations(treeline_param, elev; boundary_only=false)
ez_unprm_all = treeline_elevations(treeline_unparam, elev; boundary_only=false)

println("\n# ==================== Treeline height (ALL treeline pixels) ====================")
summarize_heights("Parametrized",   ez_param_all)
summarize_heights("Unparametrized", ez_unprm_all)

# Option B (recommended if treeline is thick): boundary-only
ez_param_bnd = treeline_elevations(treeline_param, elev; boundary_only=true)
ez_unprm_bnd = treeline_elevations(treeline_unparam, elev; boundary_only=true)

println("\n# ==================== Treeline height (BOUNDARY pixels only) ====================")
summarize_heights("Parametrized (boundary)",   ez_param_bnd)
summarize_heights("Unparametrized (boundary)", ez_unprm_bnd)
