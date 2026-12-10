"""
Figure 5: modelled treeline of the parametrized (left) and unparametrized (right)
runs, coloured by the signed vertical difference to the nearest TCD proxy point
(model − proxy elevation). Written to data/figure_5.pdf/.png.

    julia --project=. 05_plot_figure.jl [proxy.tif]
"""

using NCDatasets
using ArchGDAL
using Rasters
using Statistics
import GeoInterface as GI
import GeometryOps as GO
import GeoFormatTypes as GFT
using ImageMorphology
using NearestNeighbors
using GeoMakie, CairoMakie
include("common.jl")

# --- GMD figure standardization (font, sizes, page width, save helper) ------
# Inlined from examples/case_studies/gmd_figure_style.jl so this script is
# self-contained. Keep the two in sync if the shared standard changes.
# =============================================================================
# GMD figure style (copy of gmd_figure_style.jl)
#
# Shared figure-formatting standards for the Biome.jl GMD submission, so that
# font family, font sizes, page width, legend styling and save behaviour are
# identical across all figures by construction.
#
# GMD figure requirements addressed here:
#   - single font family, sans-serif (Helvetica / Arial recommended)
#   - vector-first output (.pdf) with embedded fonts + matching .png raster
#   - 300 dpi
#   - width >= 8 cm; we target full page width, identical across figures
#   - legend inside the figure, one font, consistent sizes
#
# NOTE ON FONT RESOLUTION
# -----------------------
# Makie resolves font *names* via Fontconfig. "Helvetica" maps to real
# Helvetica on macOS and to a metric-compatible substitute (Nimbus Sans /
# Liberation Sans / Arial) on Linux/HPC. To force a *single family* with
# regular + bold only (avoiding the "4 embedded fonts" problem GMD warns
# about), we register both styles explicitly in the theme's `fonts` block and
# reference them by the logical names :regular and :bold everywhere.
# If your machine lacks "Helvetica", change GMD_FONT / GMD_FONT_BOLD below to
# "Arial", "Nimbus Sans", or "Liberation Sans" — the one string change
# propagates to every figure.
# =============================================================================

# ---- Font family (single sans-serif, two styles only) ----------------------
const GMD_FONT      = "Helvetica"
const GMD_FONT_BOLD = "Helvetica Bold"

# ---- Page geometry ---------------------------------------------------------
# Makie sizes are in points (1 pt = 1/72 inch). 1 cm = 28.3465 pt.
# Width is a *target* for visual consistency across figures, not a hard page
# constraint — we bias it large so maps are as big and legible as possible.
const PT_PER_CM      = 72 / 2.54                 # 28.3465
const GMD_WIDTH_CM   = 24.0                       # generous target width (maps large)
const GMD_WIDTH_PT   = GMD_WIDTH_CM * PT_PER_CM   # ~= 680 pt  (similar across figures)

# ---- Tight spacing defaults (maximize map area) ----------------------------
# Small fixed gaps in points, shared so every figure packs panels and legend
# entries the same way. Kept intentionally minimal to reduce whitespace.
const GAP_PANEL   = 3    # between adjacent map panels (row/col gaps)
const GAP_LABEL   = 2    # between row-label column and first map
const LEG_PATCH   = 8    # legend colour patch size (small)
const LEG_PLGAP   = 3    # gap between patch and its label
const LEG_ENTRYGAP = 8   # gap between legend entries (colgap)
const LEG_PAD     = (2, 2, 1, 1)   # legend outer padding (l, r, t, b)

# Convenience: turn a desired centimetre height into points.
gmd_height_pt(height_cm) = height_cm * PT_PER_CM

# ---- Font sizes (one scale, shared across figures) -------------------------
# Chosen for legibility at full-page width when the PDF is scaled to ~17.5 cm.
# Namespaced with GMD_ so individual scripts may still define their own local
# FS_* constants (e.g. the grid-search diagnostics figure) without collision.
const GMD_FS_BASE   = 9       # default text / tick labels
const GMD_FS_TICK   = 9       # axis tick labels
const GMD_FS_AXLAB  = 10      # axis labels
const GMD_FS_TITLE  = 11      # panel / column titles (bold)
const GMD_FS_LABEL  = 9       # row labels, panel letters
const GMD_FS_LEGEND = 9       # legend entry labels

# ---- Raster resolution -----------------------------------------------------
# CairoMakie's PNG backend samples at `px_per_unit`. 300 dpi with points as the
# base unit means 300/72 px per point.
const GMD_PX_PER_UNIT = 300 / 72

# ---- Theme -----------------------------------------------------------------
# Apply once; every Axis/Legend/Label inherits these unless locally overridden.
function apply_gmd_theme!()
    CairoMakie.set_theme!(
        fontsize = GMD_FS_BASE,
        font     = GMD_FONT,
        fonts    = (; regular = GMD_FONT, bold = GMD_FONT_BOLD),
        Axis = (
            titlefont         = GMD_FONT_BOLD,
            titlesize         = GMD_FS_TITLE,
            xlabelfont        = GMD_FONT,
            ylabelfont        = GMD_FONT,
            xlabelsize        = GMD_FS_AXLAB,
            ylabelsize        = GMD_FS_AXLAB,
            xticklabelfont    = GMD_FONT,
            yticklabelfont    = GMD_FONT,
            xticklabelsize    = GMD_FS_TICK,
            yticklabelsize    = GMD_FS_TICK,
            xgridvisible      = false,
            ygridvisible      = false,
        ),
        Legend = (
            labelfont       = GMD_FONT,
            labelsize       = GMD_FS_LEGEND,
            framevisible    = false,
            titlefont       = GMD_FONT_BOLD,
            titlesize       = GMD_FS_TITLE,
            patchsize       = (LEG_PATCH, LEG_PATCH),
            patchlabelgap   = LEG_PLGAP,
            colgap          = LEG_ENTRYGAP,
            rowgap          = 2,
            padding         = LEG_PAD,
        ),
        Label = (
            font     = GMD_FONT,
            fontsize = GMD_FS_LABEL,
        ),
        Colorbar = (
            labelfont     = GMD_FONT,
            labelsize     = GMD_FS_AXLAB,
            ticklabelfont = GMD_FONT,
            ticklabelsize = GMD_FS_TICK,
        ),
    )
    return nothing
end

# ---- Save helper -----------------------------------------------------------
# Writes both .pdf (vector, embedded fonts) and .png (300 dpi) from one figure,
# from a single basepath (no extension). Keeps the two outputs pixel-consistent.
function save_gmd(basepath::AbstractString, fig)
    pdf_path = basepath * ".pdf"
    png_path = basepath * ".png"
    save(pdf_path, fig)                                 # vector, fonts embedded
    save(png_path, fig; px_per_unit = GMD_PX_PER_UNIT)  # 300 dpi raster
    println("Saved: ", pdf_path)
    println("Saved: ", png_path)
    return nothing
end

apply_gmd_theme!()

# -------------------- Paths --------------------
forest_nc    = TCD_NC
gt_proxy_tif = length(ARGS) >= 1 ? ARGS[1] : DEFAULT_PROXY
FIG_SUFFIX   = length(ARGS) >= 1 ? "_" * replace(basename(gt_proxy_tif), ".tif" => "") : ""
# Forest layer uses the same TCD threshold as the proxy (parsed from "_tcdNN" in its file name).
let m = match(r"tcd(\d+)", basename(gt_proxy_tif))
    global TCD_MIN = m === nothing ? 70 : parse(Int, m.captures[1])
end
elev_nc      = ELEV_NC
dst_crs      = GFT.EPSG(2056)

# Only colour points whose nearest proxy is within this distance (metres); Inf = keep all.
MAX_MATCH_DIST_M = Inf

configs = [
    (
        label        = "Parameterized",
        treeline_tif = treeline_tif(PARAM_NC),
        treeline_nc  = PARAM_NC,
        flip_gt      = true,
    ),
    (
        label        = "Unparameterized",
        treeline_tif = treeline_tif(UNPARAM_NC),
        treeline_nc  = UNPARAM_NC,
        flip_gt      = true,   # same output orientation as the parametrized run
    ),
]

# -------------------- Helper functions --------------------
function transform_to_biome_type(biome::Raster)
    group_map = Dict{Int,Int}(
        2=>1, 3=>1, 6=>1, 12=>1, 13=>1, 14=>1, 15=>1, 16=>1, 17=>1, 19=>1, 20=>1,
        4=>2, 5=>2,
        7=>3, 8=>3, 9=>3, 10=>3, 11=>3, 18=>3,
        21=>4, 22=>4, 23=>4, 24=>4, 25=>4, 26=>4,
        27=>5, 28=>5,
    )
    int_data   = Int.(biome[:, :])
    int_data[int_data .== -9999] .= 0
    group_data = similar(int_data)
    @inbounds for i in eachindex(int_data)
        v = int_data[i]
        group_data[i] = v == 0 ? 0 : get(group_map, v, 0)
    end
    return Raster(group_data, dims(biome); name="biome_group")
end

# Sample elevation (Raster resampled to the treeline grid) at lon/lat points.
# points_deg is a vector of (lon, lat) tuples from DimPoints.
function sample_elev(points_deg, elev_on_grid::Raster)
    zs = Vector{Float64}(undef, length(points_deg))
    @inbounds for (k, p) in enumerate(points_deg)
        z = elev_on_grid[X(Near(p[1])), Y(Near(p[2]))]
        zs[k] = ismissing(z) ? NaN : float(z)
    end
    return zs
end

# 2xN matrix from a vector of coordinate tuples (metres), for KDTree/knn.
function pts_to_matrix(pts)
    N = length(pts)
    m = Matrix{Float64}(undef, 2, N)
    @inbounds for k in 1:N
        m[1, k] = pts[k][1]
        m[2, k] = pts[k][2]
    end
    return m
end

function compute_panel_data(cfg, forest_mask_in, fclean_in, forest_in, gt_proxy_tif, elev_nc, dst_crs)
    treeline = Raster(cfg.treeline_tif; lazy=false)
    trees    = Raster(cfg.treeline_nc, name="biome"; lazy=false)
    trees    = transform_to_biome_type(trees)

    # Apply flips to forest and forest_mask for parametrized panel only
    forest      = forest_in
    fclean      = fclean_in
    forest_mask = forest_mask_in
    if cfg.flip_gt
        forest      = reverse(forest;      dims=2)   # flip horizontally
        fclean      = reverse(fclean;      dims=2)
        forest_mask = reverse(forest_mask; dims=2)
    end

    tarr          = coalesce.(collect(treeline), 0)
    treeline_mask = tarr .> 0
    @assert any(treeline_mask) "$(cfg.label): treeline raster has no >0 pixels."

    dp          = Rasters.DimPoints(treeline)
    src_crs     = GI.crs(treeline)
    ref_pts_deg = dp[treeline_mask]                       # ALL treeline pixels (dense set)
    ref_pts_m   = GO.reproject(ref_pts_deg; source_crs=src_crs, target_crs=dst_crs, always_xy=true)
    ref_geom_m  = GI.MultiPoint(ref_pts_m)

    # Forest boundary points
    se                    = trues(3, 3)
    er                    = erode(forest_mask, se)
    derived_boundary_mask = forest_mask .& .!er
    derived_pts_deg       = dp[derived_boundary_mask]
    derived_pts_m         = GO.reproject(derived_pts_deg; source_crs=src_crs, target_crs=dst_crs, always_xy=true)
    derived_geom_m        = GI.MultiPoint(derived_pts_m)

    d_ref_to_derived = GO.distance.((derived_geom_m,), ref_pts_m)
    d_derived_to_ref = GO.distance.((ref_geom_m,), derived_pts_m)
    println("$(cfg.label) — Forest Ref→Model  mean=$(round(mean(d_derived_to_ref), digits=1)) m  median=$(round(median(d_derived_to_ref), digits=1)) m")
    println("$(cfg.label) — Model→Forest Ref  mean=$(round(mean(d_ref_to_derived), digits=1)) m  median=$(round(median(d_ref_to_derived), digits=1)) m")

    # GT proxy
    gt_proxy = Raster(gt_proxy_tif; lazy=false)
    if cfg.flip_gt
        gt_proxy = reverse(gt_proxy; dims=2)   # flip horizontally (original commented line)
    end
    gt_proxy      = resample(gt_proxy; to=treeline, method="near")
    gt_proxy_arr  = coalesce.(collect(gt_proxy), 0)
    gt_proxy_mask = gt_proxy_arr .> 0
    @assert any(gt_proxy_mask) "$(cfg.label): GT proxy has no >0 pixels after resampling."
    gt_pts_deg = dp[gt_proxy_mask]
    gt_pts_m   = GO.reproject(gt_pts_deg; source_crs=src_crs, target_crs=dst_crs, always_xy=true)

    # ==========================================================
    #  SIGNED VERTICAL DIFFERENCE for each treeline pixel
    #  (replaces the horizontal-distance colouring)
    # ==========================================================
    elev_grid = Raster(elev_nc; lazy=false)
    if cfg.flip_gt
        # Flip the elevation like the forest and proxy layers, so model and proxy
        # elevations are read in the same (mirrored) frame as the treeline raster.
        elev_grid = reverse(elev_grid; dims=2)
    end
    elev_grid = resample(elev_grid; to=treeline, method="bilinear")

    model_z = sample_elev(ref_pts_deg, elev_grid)   # elevation at each treeline pixel
    gt_z    = sample_elev(gt_pts_deg,  elev_grid)   # elevation at each proxy pixel

    # Nearest proxy (in metres) for each treeline pixel
    gt_tree      = KDTree(pts_to_matrix(gt_pts_m))
    model_mat    = pts_to_matrix(ref_pts_m)
    idxs, dists  = knn(gt_tree, model_mat, 1, true)
    nn_idx       = [i[1] for i in idxs]
    nn_dist_m    = Float64.([d[1] for d in dists])

    vert_diff = model_z .- gt_z[nn_idx]             # + => model higher than proxy

    # Optional distance gate: points too far from any proxy are not coloured (set NaN)
    if isfinite(MAX_MATCH_DIST_M)
        @inbounds for k in eachindex(vert_diff)
            if nn_dist_m[k] > MAX_MATCH_DIST_M
                vert_diff[k] = NaN
            end
        end
    end

    # Report stats over finite values only
    valid = .!isnan.(vert_diff)
    vd = vert_diff[valid]
    println("$(cfg.label) — Vertical diff  N=$(length(vd))  bias=$(round(mean(vd), digits=1)) m  " *
            "MAE=$(round(mean(abs.(vd)), digits=1)) m  RMSE=$(round(sqrt(mean(vd.^2)), digits=1)) m  " *
            "frac_above=$(round(mean(vd .> 0), digits=3))")

    # Ensure EVERY treeline pixel renders: any residual NaN (e.g. a missing elevation
    # pixel) is filled with the median difference so no point silently disappears.
    if any(isnan, vert_diff) && !isempty(vd)
        fillval = median(vd)
        @inbounds for k in eachindex(vert_diff)
            isnan(vert_diff[k]) && (vert_diff[k] = fillval)
        end
    end

    only_trees = ifelse.(in.(trees, Ref([1, 2, 3])), 1, 0)
    trees_plot = map(x -> ismissing(x) || x == 0 ? NaN : float(x), only_trees)

    return (;
        trees_plot,
        ref_pts_deg, derived_pts_deg, gt_pts_deg,
        vert_diff,
    )
end

# -------------------- Shared forest layer (loaded once, flipping handled per-panel) --------------------
forest      = Raster(forest_nc; lazy=false)
fclean      = map(forest) do x
    (ismissing(x) || x < TCD_MIN || x > 100) ? missing : float(x)
end
forest_mask = .!ismissing.(fclean)
@assert any(forest_mask) "No forest pixels meet the chosen threshold."

# -------------------- Compute both panels --------------------
panel_data = [compute_panel_data(cfg, forest_mask, fclean, forest, gt_proxy_tif, elev_nc, dst_crs) for cfg in configs]

# -------------------- Compose figure --------------------
# GMD standardization: fix only the OUTER WIDTH to GMD_WIDTH_PT. Panel heights
# follow from each axis's own data extent (these are lon/lat scatter panels, so
# their aspect is set by the data, not by us). We do NOT impose a canvas aspect
# ratio — doing so is what previously added whitespace and distorted the maps.
# The two map columns are given equal width; the colorbar column is a thin
# fixed strip. resize_to_layout! then computes the height that exactly wraps the
# content.
const CBAR_W_PT   = 14                                # colorbar strip width
const PANEL_W_PT  = (GMD_WIDTH_PT - CBAR_W_PT) / 2    # each of the two map panels
fig = Figure(backgroundcolor=:transparent)

# Signed vertical-difference colour range, symmetric so the diverging colormap
# centers its neutral midpoint on 0.
vert_colorrange = (-600, 600)

# Diverging blue–white–red colormap for the signed vertical difference.
# Reverse(:RdBu) puts blue at the low (negative: model below proxy) end and red
# at the high (positive: model above proxy) end — red reads as "model higher".
# RdBu is colorblind-safe, satisfying the GMD CVD requirement.
const VERT_CMAP = Reverse(:RdYlBu)

# Axis styling now inherits from the GMD theme (font family + sizes). Only the
# non-font geometric options are set locally.
axis_kw = (
    backgroundcolor  = :transparent,
    xgridvisible     = false,
    ygridvisible     = false,
)

for (col, (cfg, pd)) in enumerate(zip(configs, panel_data))
    ax = Axis(fig[1, col]; title=cfg.label, titlesize=GMD_FS_TITLE, titlefont=GMD_FONT_BOLD,
              width=PANEL_W_PT, axis_kw...)

    if col == 2
        ax.yticklabelsvisible = false
    end

    # Biome groups 1–3 overlay (grey, nearly transparent)
    CairoMakie.plot!(ax, pd.trees_plot;
        colormap  = :Greys_5,
        alpha     = 0.30,
        nan_color = :transparent,
    )

    # Model treeline points (ALL pixels) coloured by SIGNED VERTICAL DIFFERENCE
    CairoMakie.scatter!(ax, pd.ref_pts_deg;
        markersize = 4,
        marker     = :rect,
        color      = pd.vert_diff,
        colormap   = VERT_CMAP,
        colorrange = vert_colorrange,
        nan_color  = :transparent,
    )

    # Forest boundary (green)
    CairoMakie.scatter!(ax, pd.derived_pts_deg; markersize=2.5, color="#009E73")

    # GT proxy (orange)
    CairoMakie.scatter!(ax, pd.gt_pts_deg; markersize=3, color="#D55E00")

    # Shared colorbar on the right of the second panel only
    if col == 2
        Colorbar(fig[1, 3];
            colormap      = VERT_CMAP,
            colorrange    = vert_colorrange,
            label         = "Vertical difference, model − closest treeline proxy point (m)",
            labelsize     = GMD_FS_AXLAB,
            labelfont     = GMD_FONT,
            ticklabelsize = GMD_FS_TICK,
            ticklabelfont = GMD_FONT,
        )
    end
end

# -------------------- Shared legend below both panels --------------------
legend_elems = [
    MarkerElement(color="#D55E00", marker=:circle, markersize=10),
    MarkerElement(color="#009E73", marker=:circle, markersize=10),
]
legend_labels = [
    "Treeline proxy points",
    "Copernicus forest boundary (tree cover density ≥ $(TCD_MIN)%)",
]
Legend(
    fig[2, 1:2],
    legend_elems,
    legend_labels;
    orientation   = :horizontal,
    tellwidth     = false,
    tellheight    = true,
    labelsize     = GMD_FS_LEGEND,
    labelfont     = GMD_FONT,
    framevisible  = false,
)

# ---- Tight gaps to maximize map area ----
# Grid: row 1 = two map panels + colorbar (cols 1-3), row 2 = legend.
# Gaps indexed 1..2 (cols) and 1 (row).
colgap!(fig.layout, 1, GAP_PANEL + 2)   # between the two map panels
colgap!(fig.layout, 2, GAP_PANEL)   # between panel 2 and the colorbar
rowgap!(fig.layout, 1, GAP_PANEL)   # between maps and legend

# Height wraps content; width is pinned by the fixed panel widths above.
resize_to_layout!(fig)

# =============================================================================
# Save — both PDF (vector, embedded fonts) and PNG (300 dpi)
# =============================================================================
save_gmd(joinpath(DATA, "figure_5" * FIG_SUFFIX), fig)