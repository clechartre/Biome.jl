"""
Treeline evaluation against the TCD proxy (step 03), boundary to boundary.

    julia --project=. 06_treeline_distance.jl [proxy.tif]

For the parametrized and unparametrized runs:
  - HORIZONTAL distance model->nearest proxy point (metres, EPSG:2056)
  - SIGNED VERTICAL difference  err_m = model_z - nn_z  (metres)
      positive => model treeline HIGHER than observed proxy
      negative => model treeline LOWER  than observed proxy
  - the fraction of matched points that sit ABOVE the proxy
Same matching and elevation grid as 05_plot_figure.jl.
"""

using Rasters
using GeoFormatTypes: EPSG
using ImageMorphology      # erode() to compute boundaries
using Statistics
using StatsBase            # median(), quantile()
using NearestNeighbors     # KDTree, knn()
include("common.jl")

# -------------------- Inputs --------------------
gt_treeline_tif = length(ARGS) >= 1 ? ARGS[1] : DEFAULT_PROXY
println("Proxy: ", gt_treeline_tif)
treeline_param_tif   = treeline_tif(PARAM_NC)
treeline_unparam_tif = treeline_tif(UNPARAM_NC)
elev_nc              = ELEV_NC

# -------------------- Settings --------------------
MAX_MATCH_DIST_M = Inf   # no cutoff: every model treeline point is scored
USE_GT_BOUNDARY_AS_REFERENCE = true

# -------------------- Load rasters --------------------
treeline_param   = Raster(treeline_param_tif;   lazy=false)
treeline_param = reverse(treeline_param; dims=2)
treeline_unparam = Raster(treeline_unparam_tif; lazy=false)
treeline_unparam = reverse(treeline_unparam; dims=2)   # same orientation fix as param
gt_treeline      = Raster(gt_treeline_tif;      lazy=false)
elev             = Raster(elev_nc;              lazy=false)

# -------------------- Common grid (EPSG:2056; elevation is the reference grid) --------------------
elev = resample(elev; crs=EPSG(2056), method="bilinear")
treeline_param   = resample(treeline_param;   to=elev, method="near")
treeline_unparam = resample(treeline_unparam; to=elev, method="near")
gt_treeline      = resample(gt_treeline;      to=elev, method="near")

@assert size(treeline_param) == size(treeline_unparam) == size(gt_treeline) == size(elev)

# -------------------- Build masks --------------------
gt_arr  = coalesce.(collect(gt_treeline), 0)
gt_mask = gt_arr .> 0
@assert any(gt_mask) "GT treeline proxy raster has no >0 pixels after resampling to elev grid."

tarr_param   = coalesce.(collect(treeline_param), 0)
tarr_unparam = coalesce.(collect(treeline_unparam), 0)
treeline_param_mask   = tarr_param .> 0
treeline_unparam_mask = tarr_unparam .> 0
@assert any(treeline_param_mask)   "Param treeline raster has no >0 pixels."
@assert any(treeline_unparam_mask) "Unparam treeline raster has no >0 pixels."

# -------------------- 1-pixel boundaries --------------------
param_boundary   = treeline_param_mask   .& .!erode(treeline_param_mask)
unparam_boundary = treeline_unparam_mask .& .!erode(treeline_unparam_mask)
@assert any(param_boundary)   "Param boundary empty."
@assert any(unparam_boundary) "Unparam boundary empty."

gt_reference_mask = USE_GT_BOUNDARY_AS_REFERENCE ?
    (gt_mask .& .!erode(gt_mask)) : gt_mask
@assert any(gt_reference_mask) "GT reference mask empty."

# -------------------- Coordinate vectors (swapped convention, kept as-is) --------------------
function xyvals_matching_array(r::Raster)
    xd = dims(r, X); yd = dims(r, Y)
    xlookup = lookup(xd); ylookup = lookup(yd)
    nrow, ncol = size(r)
    xvals = [float(xlookup[j]) for j in 1:nrow]  # indexed by row i
    yvals = [float(ylookup[i]) for i in 1:ncol]  # indexed by col j
    @assert length(xvals) == nrow
    @assert length(yvals) == ncol
    return xvals, yvals
end

xvals, yvals = xyvals_matching_array(elev)

# -------------------- Extract (x,y,z) points from a boundary mask --------------------
function mask_points_xy_z(mask::AbstractMatrix{Bool}, elev_r::Raster,
                          xvals::Vector{Float64}, yvals::Vector{Float64})
    idxs = findall(mask)
    N = length(idxs)
    N == 0 && return Matrix{Float64}(undef, 2, 0), Float64[]
    pts = Matrix{Float64}(undef, 2, N)
    zs  = Vector{Float64}(undef, N)
    k = 0
    for idx in idxs
        i, j = Tuple(idx)
        z = elev_r[i, j]
        ismissing(z) && continue
        k += 1
        pts[1, k] = xvals[i]
        pts[2, k] = yvals[j]
        zs[k]     = float(z)
    end
    k == 0 && return Matrix{Float64}(undef, 2, 0), Float64[]
    return pts[:, 1:k], zs[1:k]
end

# -------------------- NN matching: return BOTH horizontal distance and signed vertical diff --------------------
function nn_match(model_mask::AbstractMatrix{Bool}, elev_r::Raster,
                 xvals::Vector{Float64}, yvals::Vector{Float64},
                 ref_tree::KDTree, ref_z::Vector{Float64};
                 maxdist::Float64 = Inf)

    model_pts, model_z = mask_points_xy_z(model_mask, elev_r, xvals, yvals)
    @assert size(model_pts, 2) > 0 "Model boundary points empty after skipping missing elevations."

    idxs, dists = knn(ref_tree, model_pts, 1, true)
    nn_idx = [idxs[k][1]  for k in eachindex(idxs)]
    dist_m = Float64.([dists[k][1] for k in eachindex(dists)])
    nn_z   = ref_z[nn_idx]
    err_m  = model_z .- nn_z          # signed vertical difference

    if isfinite(maxdist)
        keep   = dist_m .<= maxdist
        dist_m = dist_m[keep]
        err_m  = err_m[keep]
    end
    return dist_m, err_m
end

# -------------------- Summary printing (horizontal + signed vertical) --------------------
function summarize(name::AbstractString, dist_m::Vector{Float64}, err_m::Vector{Float64})
    println("\n--- $name ---")
    println("N matched points              = ", length(err_m))
    # Horizontal
    println("Horizontal mean dist (m)      = ", round(mean(dist_m), digits=2))
    println("Horizontal median dist (m)    = ", round(median(dist_m), digits=2))
    println("Horizontal MAE (m)            = ", round(mean(abs.(dist_m)), digits=2))
    # Signed vertical
    println("Vertical bias (mean err, m)   = ", round(mean(err_m), digits=2))
    println("Vertical MAE (mean |err|, m)  = ", round(mean(abs.(err_m)), digits=2))
    println("Vertical RMSE (m)             = ", round(sqrt(mean(err_m .^ 2)), digits=2))
    println("Vertical median |err| (m)     = ", round(median(abs.(err_m)), digits=2))
    println("Fraction above proxy          = ", round(mean(err_m .> 0), digits=3))
end

# -------------------- Build KD-tree from GT reference (metres) --------------------
ref_pts, ref_z = mask_points_xy_z(gt_reference_mask, elev, xvals, yvals)
@assert size(ref_pts, 2) > 0 "GT reference has no valid elevation points."
ref_tree = KDTree(ref_pts)

# -------------------- Run --------------------
println("\n# ==================== Nearest-neighbor treeline evaluation ====================")
println("Reference                = GT treeline proxy raster")
println("Match grid               = EPSG:2056 (metres)")
println("Use GT boundary as ref   = ", USE_GT_BOUNDARY_AS_REFERENCE)
println("Max match distance (m)   = ", MAX_MATCH_DIST_M)

d_param, e_param = nn_match(param_boundary,   elev, xvals, yvals, ref_tree, ref_z; maxdist=MAX_MATCH_DIST_M)
d_unprm, e_unprm = nn_match(unparam_boundary, elev, xvals, yvals, ref_tree, ref_z; maxdist=MAX_MATCH_DIST_M)

summarize("Parametrized",   d_param, e_param)
summarize("Unparametrized", d_unprm, e_unprm)

# -------------------- MAE reduction (horizontal) for the manuscript --------------------
mae_h_param = mean(abs.(d_param))
mae_h_unprm = mean(abs.(d_unprm))
println("\nHorizontal MAE reduction (param vs unparam) = ",
        round(100 * (1 - mae_h_param / mae_h_unprm), digits=1), " %")

println("\nInterpretation:")
println("- Horizontal: smaller => model line spatially closer to the proxy.")
println("- Vertical bias sign: positive => model higher than proxy (climatic treeline);")
println("                      near zero => model tracks the realized (land-use) treeline.")