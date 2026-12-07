# Combined classification figure: GLCNMO forest-types (left block) and
# RESOLVE/ecoregions biome-types (right block), side by side. Each dataset is
# compared to BIOME4 with standard vs dominance-based competition, at 0.5°
# global and 30" continental.
#
# Side-by-side layout — one 3-row a/b/c stack, four map columns:
#
#                    GLCNMO — Forest types        RESOLVE — Biome types
#                 Global(~0.5°)  Europe(30")  Global(~0.5°)  Europe(30")
#   (a) observed  |  global  |  europe  |  |  global  |  europe  |
#   (b) standard  |          |          |  |          |          |
#   (c) dominance |          |          |  |          |          |
#                 [ 7-class forest legend ]  [ 6-class biome legend ]
#
# The two blocks use different reclassification schemes, colormaps and legends,
# so both are kept fully intact; only the plotting is merged into one Figure.
# A single width solve sizes all four map columns so they sum to GMD_WIDTH_PT.

using Rasters
import ArchGDAL
import NCDatasets
using Statistics
using LinearAlgebra
using CairoMakie
using DimensionalData
using Colors

# =============================================================================
# GMD figure standardization (font, sizes, page width, save helper)
#
#   - single sans-serif font family, regular + bold only (avoids GMD's
#     "too many embedded fonts" issue). Makie resolves names via Fontconfig:
#     "Helvetica" maps to Nimbus Sans / Liberation Sans / Arial on Linux. If it
#     is missing, change GMD_FONT / GMD_FONT_BOLD below.
#   - vector .pdf (embedded fonts) + matching 300 dpi .png
#   - legend inside the figure, consistent sizes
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

# =============================================================================
# Shared file paths — override the base folders with the KAPPA_DIR / RUN_DIR
# environment variables (same convention as micro_f1.jl).
# =============================================================================
const KS  = get(ENV, "KAPPA_DIR", "/lud11/lechartr/kappa_statistics")
const RUN = get(ENV, "RUN_DIR", "$KS/runs_2026-11-27")

# --- GLCNMO forest-type block -------------------------------------------------
# 55 km global
glcnmo_groundtruthfile_55    = "$KS/55km/ground_truth_glcnmo_all_categories_55km.nc"
glcnmo_biomefile_55          = "$RUN/output_biome4_55km_1981-2010.nc"
# glcnmo_biomedominancefile_55 = "$KS/55km/output_biomedominance.nc"
glcnmo_biomedominancefile_55 = "$RUN/output_dominance_55km_1981-2010.nc"
wissmanfile_55               = "$KS/output_Wissmann.nc"
# 1 km Europe
glcnmo_groundtruthfile_1km    = "$KS/1km/glncmo/ground_truth_glcnmo_all_categories_europe.nc"
glcnmo_biomefile_1km          = "$RUN/output_biome4_1km_1981-2010.nc"
# glcnmo_biomedominancefile_1km = "$KS/1km/new/output_biomedominance_1km_europe_filled_int16.nc"
glcnmo_biomedominancefile_1km = "$RUN/output_dominance_1km_1981-2010.nc"

# --- RESOLVE/ecoregions biome-type block -------------------------------------
# 55 km global
resolve_groundtruthfile_55    = "$KS/55km/ecoregions_global_55km_remapped.nc"
resolve_biomefile_55          = "$RUN/output_biome4_55km_1981-2010.nc"
resolve_biomedominancefile_55 = "$RUN/output_dominance_55km_1981-2010.nc"
# 1 km Europe
resolve_groundtruthfile_1km    = "$KS/1km/new/ecoregions_europe_1km_remapped.nc"
resolve_biomefile_1km          = "$RUN/output_biome4_1km_1981-2010.nc"
# resolve_biomedominancefile_1km = "$KS/1km/new/output_biomedominance_1km_europe_filled_int16.nc"
resolve_biomedominancefile_1km = "$RUN/output_dominance_1km_1981-2010.nc"

# =============================================================================
# PART 1 — GLCNMO forest-type block: load, mask, reclassify
# Shared 4/7-slot scheme:
# 0   = Ocean / outside Wissman domain → transparent
# 1   = Tree ... (BEF/BDF/NEF/NDF/Mixed/Grass)
# 255 = Land within domain but outside considered classes → gray
# =============================================================================

# -----------------------------------------------------------------------------
# Load 55 km
# -----------------------------------------------------------------------------
glcnmo_groundtruth_55    = Raster(glcnmo_groundtruthfile_55,    name="Band1", lazy=true)
glcnmo_biome_55          = Raster(glcnmo_biomefile_55,          name="biome", lazy=true)
glcnmo_biomedominance_55 = Raster(glcnmo_biomedominancefile_55, name="biome", lazy=true)
wissman_55               = Raster(wissmanfile_55,               name="climate_zone", lazy=true)

glcnmo_groundtruth_55    = coalesce(glcnmo_groundtruth_55,    missing, -9999)
glcnmo_biome_55          = coalesce(glcnmo_biome_55,          missing, -9999)
glcnmo_biomedominance_55 = coalesce(glcnmo_biomedominance_55, missing, -9999)
wissman_55               = coalesce(wissman_55,               missing, -9999)

# -----------------------------------------------------------------------------
# Load 1 km
# -----------------------------------------------------------------------------
glcnmo_groundtruth_1km    = Raster(glcnmo_groundtruthfile_1km,    name="Band1", lazy=true)
glcnmo_biome_1km          = Raster(glcnmo_biomefile_1km,          name="biome", lazy=true)
glcnmo_biomedominance_1km = Raster(glcnmo_biomedominancefile_1km, name="biome", lazy=true)

glcnmo_groundtruth_1km    = coalesce(glcnmo_groundtruth_1km,    missing, -9999)
glcnmo_biome_1km          = coalesce(glcnmo_biome_1km,          missing, -9999)
glcnmo_biomedominance_1km = coalesce(glcnmo_biomedominance_1km, missing, -9999)

# -----------------------------------------------------------------------------
# Land masks
# Global (55 km): Wissman extent. Europe (1 km): BIOME4 extent.
# -----------------------------------------------------------------------------
function make_land_mask(raster::Raster)
    mask = similar(raster, Bool)
    @inbounds for (i, val) in enumerate(raster)
        mask[i] = !ismissing(val) && Int(val) != 0 && Int(val) != -9999
    end
    return mask
end

land_mask_55  = make_land_mask(wissman_55)
land_mask_1km = make_land_mask(glcnmo_biome_1km)

# -----------------------------------------------------------------------------
# BIOME4 reclassification — matches kappa script groupings exactly
# -----------------------------------------------------------------------------
const BEFBIOMES          = Set([1])
const BDFBIOMES          = Set([2, 3, 4])
const NEFBIOMES          = Set([5, 8, 10])
const NDFBIOMES          = Set([11])
const MIXEDFORESTBIOMES  = Set([6, 7, 9])
const GRASSBIOMES        = Set([12, 16, 19, 20, 13, 14, 22, 23, 24, 25])

function reclassify_biome_foresttype(biome_raster::Raster, land_mask::Raster)
    reclassified = similar(biome_raster, Int32)
    @inbounds for (i, val) in enumerate(biome_raster)
        if !land_mask[i]
            reclassified[i] = 0       # outside domain → transparent
        elseif ismissing(val)
            reclassified[i] = 255     # land but no prediction → gray
        else
            v = Int(val)
            if v in BEFBIOMES
                reclassified[i] = 1
            elseif v in BDFBIOMES
                reclassified[i] = 2
            elseif v in NEFBIOMES
                reclassified[i] = 3
            elseif v in NDFBIOMES
                reclassified[i] = 4
            elseif v in MIXEDFORESTBIOMES
                reclassified[i] = 5
            elseif v in GRASSBIOMES
                reclassified[i] = 6
            else
                reclassified[i] = 255  # non-forest land → gray
            end
        end
    end
    return reclassified
end

glcnmo_predicted_biome4_55  = reclassify_biome_foresttype(glcnmo_biome_55,          land_mask_55)
glcnmo_predicted_dom_55     = reclassify_biome_foresttype(glcnmo_biomedominance_55,  land_mask_55)
glcnmo_predicted_biome4_1km = reclassify_biome_foresttype(glcnmo_biome_1km,         land_mask_1km)
glcnmo_predicted_dom_1km    = reclassify_biome_foresttype(glcnmo_biomedominance_1km, land_mask_1km)

# -----------------------------------------------------------------------------
# GLCNMO ground truth reclassification
# Codes 1–5 map directly to BEF/BDF/NEF/NDF/Mixed; everything else → gray
# -----------------------------------------------------------------------------
function reclassify_groundtruth_foresttype(gt_raster::Raster, land_mask::Raster)
    reclassified = similar(gt_raster, Int32)
    @inbounds for (i, val) in enumerate(gt_raster)
        if !land_mask[i]
            reclassified[i] = 0
        elseif ismissing(val)
            reclassified[i] = 255
        else
            x = Int(round(Float64(val)))
            if 1 <= x <= 5
                reclassified[i] = x
            else
                reclassified[i] = 255
            end
        end
    end
    return reclassified
end

glcnmo_groundtruth_remapped_55  = reclassify_groundtruth_foresttype(glcnmo_groundtruth_55,  land_mask_55)
glcnmo_groundtruth_remapped_1km = reclassify_groundtruth_foresttype(glcnmo_groundtruth_1km, land_mask_1km)

# =============================================================================
# PART 2 — RESOLVE/ecoregions biome-type block: load, reclassify
# Shared 7-class scheme (only 6 populated):
# 0  = Other/Masked
# 1  = Tropical Forest
# 2  = Temperate/Boreal Forest
# 3  = Savanna & Tropical Grassland
# 4  = Temperate Grassland & Shrubland
# 5  = Tundra
# 6  = Desert
# =============================================================================

# -----------------------------------------------------------------------------
# Load 55 km
# -----------------------------------------------------------------------------
resolve_groundtruth_55    = Raster(resolve_groundtruthfile_55,    name="Band1", lazy=true)
resolve_biome_55          = Raster(resolve_biomefile_55,          name="biome", lazy=true)
resolve_biomedominance_55 = Raster(resolve_biomedominancefile_55, name="biome", lazy=true)

resolve_groundtruth_55    = coalesce(resolve_groundtruth_55,    missing, -9999)
resolve_biome_55          = coalesce(resolve_biome_55,          missing, -9999)
resolve_biomedominance_55 = coalesce(resolve_biomedominance_55, missing, -9999)

# -----------------------------------------------------------------------------
# Load 1 km — both biome files use Band1, ecoregions also Band1
# -----------------------------------------------------------------------------
resolve_groundtruth_1km    = Raster(resolve_groundtruthfile_1km,    name="Band1", lazy=true)
resolve_biome_1km          = Raster(resolve_biomefile_1km,          name="biome", lazy=true)
resolve_biomedominance_1km = Raster(resolve_biomedominancefile_1km, name="biome", lazy=true)

resolve_groundtruth_1km    = coalesce(resolve_groundtruth_1km,    missing, -9999)
resolve_biome_1km          = coalesce(resolve_biome_1km,          missing, -9999)
resolve_biomedominance_1km = coalesce(resolve_biomedominance_1km, missing, -9999)

# -----------------------------------------------------------------------------
# Ecoregion reclassification
# -----------------------------------------------------------------------------
const ECOREGION_REMAP = Dict(
     1 => 1,
     2 => 1,
     3 => 1,
     4 => 2,
     5 => 2,
     6 => 2,
     7 => 3,
     8 => 4,
     9 => 3,
    10 => 4,
    11 => 5,
    12 => 2,
    13 => 6,
    14 => 0,
)

function reclassify_ecoregions(ecoregion_raster::Raster)
    reclassified = similar(ecoregion_raster)
    @inbounds for (i, val) in enumerate(ecoregion_raster)
        if ismissing(val)
            reclassified[i] = 0
        else
            x = Int(round(Float64(val)))
            reclassified[i] = get(ECOREGION_REMAP, x, 0)
        end
    end
    return reclassified
end

# -----------------------------------------------------------------------------
# BIOME4 reclassification
# -----------------------------------------------------------------------------
const BIOME4_REMAP = Dict(
     1 => 1,
     2 => 1,
     3 => 1,
     4 => 2,
     5 => 2,
     6 => 2,
     7 => 2,
     8 => 2,
     9 => 2,
    10 => 2,
    11 => 2,
    12 => 3,
    13 => 4,
    14 => 4,
    15 => 4,
    16 => 3,
    17 => 6,
    18 => 6,
    19 => 3,
    20 => 4,
    21 => 6,
    22 => 5,
    23 => 5,
    24 => 5,
    25 => 5,
    26 => 5,
    27 => 0,
    28 => 0,
)

function reclassify_biome(biome_raster::Raster)
    reclassified = similar(biome_raster)
    @inbounds for (i, val) in enumerate(biome_raster)
        if ismissing(val)
            reclassified[i] = 0
        else
            reclassified[i] = get(BIOME4_REMAP, Int(val), 0)
        end
    end
    return reclassified
end

# -----------------------------------------------------------------------------
# Reclassify all six rasters
# -----------------------------------------------------------------------------
resolve_predicted_biome4_55 = reclassify_biome(resolve_biome_55)
resolve_predicted_dom_55    = reclassify_biome(resolve_biomedominance_55)

resolve_groundtruth_remapped_55 = reclassify_ecoregions(resolve_groundtruth_55)
resolve_valid_mask_55 = resolve_predicted_biome4_55 .!= 0
resolve_groundtruth_remapped_55 = map((gt, v) -> v ? gt : 0, resolve_groundtruth_remapped_55, resolve_valid_mask_55)

resolve_predicted_biome4_1km = reclassify_biome(resolve_biome_1km)
resolve_predicted_dom_1km    = reclassify_biome(resolve_biomedominance_1km)

resolve_groundtruth_remapped_1km = reclassify_ecoregions(resolve_groundtruth_1km)
resolve_valid_mask_1km = resolve_predicted_biome4_1km .!= 0
resolve_groundtruth_remapped_1km = map((gt, v) -> v ? gt : 0, resolve_groundtruth_remapped_1km, resolve_valid_mask_1km)

# =============================================================================
# PART 3 — Coarsen 1 km rasters for plotting only (factor 10 → ~10 km)
# =============================================================================
const COARSEN_FACTOR = 10

function coarsen_nn(r::Raster, factor::Int)
    xs = collect(lookup(r, X))
    ys = collect(lookup(r, Y))
    data = Array(r[:, :])
    xi = 1:factor:length(xs)
    yi = 1:factor:length(ys)
    return Raster(data[xi, yi], (X(xs[xi]), Y(ys[yi])); missingval=zero(eltype(data)))
end

# GLCNMO block
glcnmo_groundtruth_remapped_1km_plot = coarsen_nn(glcnmo_groundtruth_remapped_1km, COARSEN_FACTOR)
glcnmo_predicted_biome4_1km_plot     = coarsen_nn(glcnmo_predicted_biome4_1km,     COARSEN_FACTOR)
glcnmo_predicted_dom_1km_plot        = coarsen_nn(glcnmo_predicted_dom_1km,        COARSEN_FACTOR)

# RESOLVE block
resolve_groundtruth_remapped_1km_plot = coarsen_nn(resolve_groundtruth_remapped_1km, COARSEN_FACTOR)
resolve_predicted_biome4_1km_plot     = coarsen_nn(resolve_predicted_biome4_1km,     COARSEN_FACTOR)
resolve_predicted_dom_1km_plot        = coarsen_nn(resolve_predicted_dom_1km,        COARSEN_FACTOR)

# =============================================================================
# PART 4 — Colormaps, class names, matrix conversion
# =============================================================================

# --- GLCNMO forest-type scheme (7 slots; slot 7 = not considered / gray) ------
const FOREST_CMAP = cgrad([
    RGB(0.1059, 0.3961, 0.0667),   # 1 → BEF   (dark green)
    RGB(0.4863, 0.7333, 0.2196),   # 2 → BDF   (lighter glossy green)
    RGB(0.1608, 0.0863, 0.9216),   # 3 → NEF   (deep blue)
    RGB(0.3412, 0.8,    1.0),      # 4 → NDF   (light cyan-blue)
    RGB(0.0,    0.5020, 0.5020),   # 5 → Mixed (teal)
    RGB(1.0,    1.0,    0.7),      # 6 → Grass (light yellow)
    RGB(0.7,    0.7,    0.7),      # 7 → Not considered (gray)
], 7; categorical=true)

const FOREST_CLASS_COLORS = [
    RGB(0.1059, 0.3961, 0.0667),
    RGB(0.4863, 0.7333, 0.2196),
    RGB(0.1608, 0.0863, 0.9216),
    RGB(0.3412, 0.8,    1.0),
    RGB(0.0,    0.5020, 0.5020),
    RGB(1.0,    1.0,    0.7),
    RGB(0.7,    0.7,    0.7),
]

const FOREST_CLASSNAMES = [
    "Broadleaf evergreen",
    "Broadleaf deciduous",
    "Needleleaf evergreen",
    "Needleleaf deciduous",
    "Mixed forest",
    "Grass",
    "Not considered",
]

# --- RESOLVE biome-type scheme (6 classes) -----------------------------------
const BIOME_CMAP = cgrad([
    RGB(0.1059, 0.3961, 0.0667),   # 1 → Tropical Forest     (dark green)
    RGB(0.3412, 0.6510, 0.2941),   # 2 → Temp/Boreal Forest  (mid green)
    RGB(0.9882, 0.8980, 0.4627),   # 3 → Savanna/Trop. Grass (straw yellow)
    RGB(0.7647, 0.6902, 0.2392),   # 4 → Temp. Grass/Shrub   (olive)
    RGB(0.7,    0.85,   0.95),     # 5 → Tundra              (pale blue)
    RGB(0.8706, 0.7216, 0.3294),   # 6 → Desert              (sandy brown)
], 6; categorical=true)

const BIOME_CLASS_COLORS = [
    RGB(0.1059, 0.3961, 0.0667),
    RGB(0.3412, 0.6510, 0.2941),
    RGB(0.9882, 0.8980, 0.4627),
    RGB(0.7647, 0.6902, 0.2392),
    RGB(0.7,    0.85,   0.95),
    RGB(0.8706, 0.7216, 0.3294),
]

const BIOME_CLASSNAMES = [
    "Tropical forest",
    "Temperate/Boreal forest",
    "Savanna & tropical grassland",
    "Temperate grassland & shrubland",
    "Tundra",
    "Desert",
]

const COL_TITLES = ["Global (~0.5°)", "Europe (30\")"]

# Forest block: 0 → transparent, 255 → slot 7 (gray)
function forest_raster_to_matrix(r::Raster)
    xs   = collect(lookup(r, X))
    ys   = collect(lookup(r, Y))
    data = Float32.(Array(r[:, :]))
    data[data .== 0f0]   .= NaN32   # ocean → transparent
    data[data .== 255f0] .= 7f0     # not-considered land → gray slot
    if length(ys) >= 2 && ys[2] < ys[1]
        ys   = reverse(ys)
        data = reverse(data, dims=2)
    end
    return xs, ys, data
end

# Biome block: 0 → transparent
function biome_raster_to_matrix(r::Raster)
    xs   = collect(lookup(r, X))
    ys   = collect(lookup(r, Y))
    data = Float32.(Array(r[:, :]))
    data[data .== 0f0] .= NaN32
    if length(ys) >= 2 && ys[2] < ys[1]
        ys   = reverse(ys)
        data = reverse(data, dims=2)
    end
    return xs, ys, data
end

function plot_forest_heatmap!(ax, xs, ys, data)
    CairoMakie.heatmap!(ax, xs, ys, data;
        colormap   = FOREST_CMAP,
        colorrange = (1, 7),
        nan_color  = :transparent,
        rasterize  = 4,
    )
end

function plot_biome_heatmap!(ax, xs, ys, data)
    CairoMakie.heatmap!(ax, xs, ys, data;
        colormap   = BIOME_CMAP,
        colorrange = (1, 6),
        nan_color  = :transparent,
        rasterize  = 4,
    )
end

# =============================================================================
# PART 5 — Prepare all matrices
# =============================================================================

# --- GLCNMO ---
g_xs_gt_55,  g_ys_gt_55,  g_data_gt_55  = forest_raster_to_matrix(glcnmo_groundtruth_remapped_55)
g_xs_b4_55,  g_ys_b4_55,  g_data_b4_55  = forest_raster_to_matrix(glcnmo_predicted_biome4_55)
g_xs_dom_55, g_ys_dom_55, g_data_dom_55 = forest_raster_to_matrix(glcnmo_predicted_dom_55)

g_xs_gt_1km,  g_ys_gt_1km,  g_data_gt_1km  = forest_raster_to_matrix(glcnmo_groundtruth_remapped_1km_plot)
g_xs_b4_1km,  g_ys_b4_1km,  g_data_b4_1km  = forest_raster_to_matrix(glcnmo_predicted_biome4_1km_plot)
g_xs_dom_1km, g_ys_dom_1km, g_data_dom_1km = forest_raster_to_matrix(glcnmo_predicted_dom_1km_plot)

# --- RESOLVE ---
r_xs_gt_55,  r_ys_gt_55,  r_data_gt_55  = biome_raster_to_matrix(resolve_groundtruth_remapped_55)
r_xs_b4_55,  r_ys_b4_55,  r_data_b4_55  = biome_raster_to_matrix(resolve_predicted_biome4_55)
r_xs_dom_55, r_ys_dom_55, r_data_dom_55 = biome_raster_to_matrix(resolve_predicted_dom_55)

r_xs_gt_1km,  r_ys_gt_1km,  r_data_gt_1km  = biome_raster_to_matrix(resolve_groundtruth_remapped_1km_plot)
r_xs_b4_1km,  r_ys_b4_1km,  r_data_b4_1km  = biome_raster_to_matrix(resolve_predicted_biome4_1km_plot)
r_xs_dom_1km, r_ys_dom_1km, r_data_dom_1km = biome_raster_to_matrix(resolve_predicted_dom_1km_plot)


# =============================================================================
# PART 6 — Axis sizing from data extents (shared four-column width solve)
#
# GMD standardization: the four map columns together span GMD_WIDTH_PT. Both
# datasets share identical 55 km / 1 km extents, so there are only two distinct
# aspect ratios (global, Europe), each appearing twice. A common panel height H
# gives column widths H*aspect_55 and H*aspect_1km; the row-label column and the
# three inter-panel gaps plus the block separator are reserved first.
#
#   total map width = 2*(w_55 + w_1km) = avail_map_w_pt
#   => H*(2*aspect_55 + 2*aspect_1km) = avail_map_w_pt
# =============================================================================

# Native aspect ratios (width / height in data units). Both datasets share the
# same global and Europe grids, so GLCNMO's extents define both.
aspect_55  = abs(g_xs_gt_55[end]  - g_xs_gt_55[1])  / abs(g_ys_gt_55[end]  - g_ys_gt_55[1])
aspect_1km = abs(g_xs_gt_1km[end] - g_xs_gt_1km[1]) / abs(g_ys_gt_1km[end] - g_ys_gt_1km[1])

# Column indices (no spacer column; block separation is a wider gap):
#   0 = rotated row-label column
#   1 = GLCNMO  global      2 = GLCNMO  Europe
#   3 = RESOLVE global      4 = RESOLVE Europe
# Gaps: 1 = label→map, 2 = within GLCNMO, 3 = block separator, 4 = within RESOLVE.
#
# The row-label column holds the rotated a/b/c captions. The (c) caption wraps to
# three lines; rotated 90° those lines stack horizontally, so the reserved width
# must accommodate roughly three line-heights of the label font rather than a
# single glyph height — otherwise the text overruns column 1's y-axis.
const ROWLABEL_W_PT = 3 * GMD_FS_LABEL + 8
const COLGAP_LBL_PT = GAP_LABEL     # row-label col → first map col
const COLGAP_MAP_PT = GAP_PANEL     # between the two maps within a block
const BLOCK_SEP_PT  = GAP_PANEL * 2 # wider gap separating the two datasets

# Reserve label col + its gap, two intra-block map gaps, and the block separator.
avail_map_w_pt = GMD_WIDTH_PT - ROWLABEL_W_PT - COLGAP_LBL_PT -
                 2 * COLGAP_MAP_PT - BLOCK_SEP_PT

panel_h_pt = avail_map_w_pt / (2 * aspect_55 + 2 * aspect_1km)
w_55  = panel_h_pt * aspect_55
w_1km = panel_h_pt * aspect_1km
h_55  = panel_h_pt
h_1km = panel_h_pt

# =============================================================================
# PART 7 — Build the combined figure
#
# Row layout:
#   1 : dataset headers (GLCNMO / RESOLVE), each spanning its two map columns
#   2 : sub-column titles (Global / Europe) for both blocks
#   3 : (a) observed
#   4 : (b) standard BIOME4
#   5 : (c) dominance-based BIOME4
#   6 : legends (7-class forest under cols 1–2, 6-class biome under cols 4–5)
#
# Column layout:
#   0 : rotated a/b/c row labels (shared across both datasets)
#   1 : GLCNMO global    2 : GLCNMO Europe
#   3 : RESOLVE global   4 : RESOLVE Europe
# =============================================================================

const GLCNMO_COLS  = (1, 2)
const RESOLVE_COLS = (3, 4)

fig = Figure(backgroundcolor = :transparent)

# ── Dataset headers (row 1) ──────────────────────────────────────────────────
Label(fig[1, GLCNMO_COLS[1]:GLCNMO_COLS[2]], "GLCNMO";
    font = GMD_FONT_BOLD, fontsize = GMD_FS_TITLE, halign = :center, tellwidth = false)
Label(fig[1, RESOLVE_COLS[1]:RESOLVE_COLS[2]], "RESOLVE ecoregions";
    font = GMD_FONT_BOLD, fontsize = GMD_FS_TITLE, halign = :center, tellwidth = false)

# ── Sub-column titles (row 2): Global / Europe under each dataset header ──────
for c in (GLCNMO_COLS[1], RESOLVE_COLS[1])
    Label(fig[2, c], COL_TITLES[1];
        font = GMD_FONT, fontsize = GMD_FS_LABEL, halign = :center, tellwidth = false)
end
for c in (GLCNMO_COLS[2], RESOLVE_COLS[2])
    Label(fig[2, c], COL_TITLES[2];
        font = GMD_FONT, fontsize = GMD_FS_LABEL, halign = :center, tellwidth = false)
end

# ── Shared row labels (column 0, rows 3–5) ───────────────────────────────────
const ROW_LABELS = [
    "(a) Evaluation",
    "(b) Standard BIOME4\ncompetition",
    "(c) BIOME4 with\ndominance based\ncompetition",
]
for (offset, lbl) in enumerate(ROW_LABELS)
    Label(fig[2 + offset, 0], lbl;
        font       = GMD_FONT,
        fontsize   = GMD_FS_LABEL,
        rotation   = π/2,
        halign     = :center,
        valign     = :center,
        tellheight = false,
        tellwidth  = false,
    )
end

# Pin the row-label column to the reserved width so the rotated (c) caption cannot
# push into column 1's y-axis.
colsize!(fig.layout, 0, Fixed(ROWLABEL_W_PT))

# ── One axis + heatmap into a given cell ─────────────────────────────────────
# `show_x` toggles x tick labels (bottom row only); `show_y` toggles y tick
# labels (leftmost global column of each block only).
function draw_panel!(fig, row, col, w, h, xs, ys, data, plotfn; show_x, show_y)
    ax = Axis(
        fig[row, col];
        backgroundcolor   = :transparent,
        width             = w,
        height            = h,
        xticklabelsize    = show_x ? GMD_FS_TICK : 0,
        yticklabelsize    = show_y ? GMD_FS_TICK : 0,
        xticklabelfont    = GMD_FONT,
        yticklabelfont    = GMD_FONT,
        xticksvisible     = show_x,
        yticksvisible     = show_y,
        xticklabelsvisible = show_x,
        yticklabelsvisible = show_y,
        ylabelvisible     = show_y,
        leftspinevisible  = true,
        xgridvisible      = false,
        ygridvisible      = false,
        topspinevisible   = true,
        rightspinevisible = true,
    )
    plotfn(ax, xs, ys, data)
    return ax
end

# ── Panel data per block: (global_matrix..., europe_matrix...) by a/b/c row ───
glcnmo_rows = [
    (g_xs_gt_55,  g_ys_gt_55,  g_data_gt_55,  g_xs_gt_1km,  g_ys_gt_1km,  g_data_gt_1km),
    (g_xs_b4_55,  g_ys_b4_55,  g_data_b4_55,  g_xs_b4_1km,  g_ys_b4_1km,  g_data_b4_1km),
    (g_xs_dom_55, g_ys_dom_55, g_data_dom_55, g_xs_dom_1km, g_ys_dom_1km, g_data_dom_1km),
]
resolve_rows = [
    (r_xs_gt_55,  r_ys_gt_55,  r_data_gt_55,  r_xs_gt_1km,  r_ys_gt_1km,  r_data_gt_1km),
    (r_xs_b4_55,  r_ys_b4_55,  r_data_b4_55,  r_xs_b4_1km,  r_ys_b4_1km,  r_data_b4_1km),
    (r_xs_dom_55, r_ys_dom_55, r_data_dom_55, r_xs_dom_1km, r_ys_dom_1km, r_data_dom_1km),
]

# Render both blocks. Bottom row (offset 3 → row 5) shows x labels; only the
# GLCNMO global column (col 1) shows y labels — the RESOLVE block carries no
# y tick labels.
for (offset, (xs1, ys1, d1, xs2, ys2, d2)) in enumerate(glcnmo_rows)
    row    = 2 + offset
    show_x = offset == length(glcnmo_rows)
    draw_panel!(fig, row, GLCNMO_COLS[1], w_55,  h_55,  xs1, ys1, d1,
                plot_forest_heatmap!; show_x = show_x, show_y = true)
    draw_panel!(fig, row, GLCNMO_COLS[2], w_1km, h_1km, xs2, ys2, d2,
                plot_forest_heatmap!; show_x = show_x, show_y = false)
end
for (offset, (xs1, ys1, d1, xs2, ys2, d2)) in enumerate(resolve_rows)
    row    = 2 + offset
    show_x = offset == length(resolve_rows)
    draw_panel!(fig, row, RESOLVE_COLS[1], w_55,  h_55,  xs1, ys1, d1,
                plot_biome_heatmap!; show_x = show_x, show_y = false)
    draw_panel!(fig, row, RESOLVE_COLS[2], w_1km, h_1km, xs2, ys2, d2,
                plot_biome_heatmap!; show_x = show_x, show_y = false)
end

# ── Legends (row 6), one under each block's column pair ───────────────────────
Legend(
    fig[6, GLCNMO_COLS[1]:GLCNMO_COLS[2]],
    [MarkerElement(color=c, marker=:rect, markersize=10) for c in FOREST_CLASS_COLORS],
    FOREST_CLASSNAMES;
    labelsize       = GMD_FS_LEGEND,
    labelfont       = GMD_FONT,
    framevisible    = false,
    backgroundcolor = :transparent,
    orientation     = :horizontal,
    nbanks          = 3,
    halign          = :center,
    valign          = :center,
    tellwidth       = false,
    patchsize       = (10, 10),
    padding         = (4, 4, 2, 2),
)
Legend(
    fig[6, RESOLVE_COLS[1]:RESOLVE_COLS[2]],
    [MarkerElement(color=c, marker=:rect, markersize=10) for c in BIOME_CLASS_COLORS],
    BIOME_CLASSNAMES;
    labelsize       = GMD_FS_LEGEND,
    labelfont       = GMD_FONT,
    framevisible    = false,
    backgroundcolor = :transparent,
    orientation     = :horizontal,
    nbanks          = 3,
    halign          = :center,
    valign          = :center,
    tellwidth       = false,
)

# ── Layout spacing ───────────────────────────────────────────────────────────
colgap!(fig.layout, 1, COLGAP_LBL_PT)   # row-label col (0) → GLCNMO global (1)
colgap!(fig.layout, 2, COLGAP_MAP_PT)   # GLCNMO global (1) → GLCNMO Europe (2)
colgap!(fig.layout, 3, BLOCK_SEP_PT)    # GLCNMO Europe (2) → RESOLVE global (3)
colgap!(fig.layout, 4, COLGAP_MAP_PT)   # RESOLVE global (3) → RESOLVE Europe (4)

# Header / sub-title / legend rows fixed; panel rows follow their axis heights.
rowsize!(fig.layout, 1, Fixed(GMD_FS_TITLE + 4))          # dataset headers
rowsize!(fig.layout, 2, Fixed(GMD_FS_LABEL + 4))          # Global/Europe titles
rowsize!(fig.layout, 6, Fixed(3 * GMD_FS_LEGEND + 10))    # legends (3 banks)

rowgap!(fig.layout, 1, GAP_LABEL)   # headers → sub-titles
rowgap!(fig.layout, 2, GAP_PANEL)   # sub-titles → (a)
rowgap!(fig.layout, 3, GAP_PANEL)   # (a) → (b)
rowgap!(fig.layout, 4, GAP_PANEL)   # (b) → (c)
rowgap!(fig.layout, 5, GAP_PANEL)   # (c) → legends

# The four panel widths sum to the available map width, so the figure width
# already lands at GMD_WIDTH_PT; resize_to_layout! computes the matching total
# height from the true panel aspect ratios without distorting the maps.
resize_to_layout!(fig)
@info "Figure size (pt)" size(fig.scene)
@info "Figure width (cm)" size(fig.scene)[1] / PT_PER_CM

# =============================================================================
# PART 8 — Save (PDF vector + PNG 300 dpi via shared helper)
# =============================================================================
out_dir  = "$KS/"
out_base = joinpath(out_dir, "combined_glcnmo_and_resolve_sidebyside_55km_and_1km")

save_gmd(out_base, fig)