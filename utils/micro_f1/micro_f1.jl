# =============================================================================
# micro-F1 / per-class F1 evaluation of BIOME4 and BIOMEDominance against
# GLCNMO land cover and RESOLVE ecoregions (Table 2 of the manuscript).
#
#   ground truth  ∈ {GLCNMO, RESOLVE}
#   grouping      ∈ {Tree/Grass, Forest types (GLCNMO) | Biome types (RESOLVE)}
#   resolution    ∈ {0.5° global ("global"), 30" Europe ("europe")}
#   model         ∈ {BIOMEDominance, BIOME4}
#
# Definitions (see also the detail CSV written next to the table):
#   * Non-natural vegetation (GLCNMO cropland 11, paddy 12, cropland/other
#     vegetation mosaic 13, urban 18) and water (GLCNMO 20) are removed from the
#     analysis before anything else (DROP_NOTE below).
#   * Classes: every grouping has a set of SCORED classes (the rows of Table 2)
#     that covers every model biome code, plus one "Unmatched" bucket for
#     ground-truth classes without a model counterpart (GLCNMO mangrove 14 and
#     wetland 15; RESOLVE mangroves 14). Mangroves are always Unmatched.
#     Barren and land ice are a scored class ("Desert, barren and ice" in
#     Tree/Grass, "Non-forest" in Forest types, "Barren and ice" in Biome types).
#   * A cell is evaluated when both models predict a biome (codes 1–28) and the
#     ground truth maps to a scored class. Unmatched ground-truth cells are
#     excluded and counted in the table. Every model code maps to a scored class,
#     so prediction values are never used to drop a cell and both models are
#     always scored on the identical set of cells.
#   * Per-class F1_k = 2·TP_k / (2·TP_k + FP_k + FN_k).
#   * micro-F1 = 2·ΣTP / (2·ΣTP + ΣFP + ΣFN) over the scored classes. Because
#     the confusion matrix is closed over the scored classes, ΣFP = ΣFN and
#     micro-F1 equals overall accuracy on the evaluated cells (checked below).
#     For two classes it is fully determined by the two per-class F1 values:
#         micro/(1-micro) = Σ_k F1_k / (2(1-F1_k)).
#   * A scored class with no ground-truth cells in the domain is "Not tested".
#     Predictions of that class on evaluated cells still count as FP.
#
# Usage:
#   julia --project=<Biome.jl> utils/micro_f1/micro_f1.jl [config.jl]
# The optional config file must define `FILES` and `OUTDIR` (same layout as
# the defaults below) and overrides them.
# =============================================================================

using Rasters
import ArchGDAL
import NCDatasets
using Printf

# =============================================================================
# Input files: (path, variable)
# =============================================================================
# All paths are utils/micro_f1/data/ (override with MICROF1_DATA).
const DATA = get(ENV, "MICROF1_DATA", joinpath(@__DIR__, "data"))
const RUN = joinpath(DATA, "runs")
const GT  = joinpath(DATA, "ground_truth")

FILES = Dict(
    :global => (
        biome4     = ("$RUN/output_biome4_55km_1981-2010.nc",    "biome"),
        dominance  = ("$RUN/output_dominance_55km_1981-2010.nc", "biome"),
        glcnmo     = ("$GT/55km/glcnmo_0.5deg.nc", "Band1"),
        resolve    = ("$GT/55km/resolve_0.5deg.nc", "Band1"),
    ),
    :europe => (
        biome4     = ("$RUN/output_biome4_1km_1981-2010.nc",     "biome"),
        dominance  = ("$RUN/output_dominance_1km_1981-2010.nc",  "biome"),
        glcnmo     = ("$GT/1km/glcnmo_30s.nc", "Band1"),
        resolve    = ("$GT/1km/resolve_30s.nc", "Band1"),
    ),
)
OUTDIR = joinpath(DATA, "results")

isempty(ARGS) || include(ARGS[1])

# =============================================================================
# Loading — Int16 matrix (X, Y), -9999 for missing/fill, flipped to match the
# reference grid if needed.
# =============================================================================
const NODATA = Int16(-9999)

function load_int(path::AbstractString, var::AbstractString; ref=nothing)
    r  = Raster(path; name=var, lazy=false)
    r  = permutedims(r, (X, Y))
    mv = missingval(r)
    A  = Array(read(r))
    out = Matrix{Int16}(undef, size(A))
    @inbounds for i in eachindex(A)
        v = A[i]
        if ismissing(v) || (mv !== nothing && !ismissing(mv) && v == mv)
            out[i] = NODATA
        else
            f = Float64(v)
            out[i] = (isnan(f) || abs(f) > 1e6) ? NODATA : Int16(round(f))
        end
    end
    xs = collect(lookup(r, X)); ys = collect(lookup(r, Y))
    if ref !== nothing
        rxs, rys = ref
        size(out) == (length(rxs), length(rys)) ||
            error("Grid size mismatch: $path $(size(out)) vs reference $((length(rxs), length(rys)))")
        if !isapprox(xs, rxs; atol=1e-3)
            isapprox(reverse(xs), rxs; atol=1e-3) || error("X coordinates differ: $path")
            out = out[end:-1:1, :]
        end
        if !isapprox(ys, rys; atol=1e-3)
            isapprox(reverse(ys), rys; atol=1e-3) || error("Y coordinates differ: $path")
            out = out[:, end:-1:1]
        end
    end
    return out, (xs, ys)
end

# =============================================================================
# Class schemes. Each mapping returns a class index; 0 = drop the cell
# (ground truth only). The last class of each scheme is "Unmatched" (ground
# truth only, never scored, cells excluded).
#
# Shared rules: woodland is scored as tree/forest; tundra is grass in the
# Tree/Grass grouping; GLCNMO sparse vegetation is savanna (grass/shrub);
# RESOLVE deserts are desert; mangroves are always Unmatched; non-natural
# vegetation and water are removed.
#
# BIOME4 / BIOMEDominance biome codes:
#   1 trop. evergreen forest, 2 trop. semi-deciduous forest, 3 trop. deciduous
#   forest/woodland, 4 temp. deciduous forest, 5 temp. conifer forest, 6 warm
#   mixed forest, 7 cool mixed forest, 8 cool conifer forest, 9 cold mixed
#   forest, 10 evergreen taiga/montane, 11 deciduous taiga/montane, 12 trop.
#   savanna, 13 trop. xerophytic shrubland, 14 temp. xerophytic shrubland,
#   15 temp. sclerophyll woodland, 16 temp. broadleaved savanna, 17 open conifer
#   woodland, 18 boreal parkland, 19 trop. grassland, 20 temp. grassland,
#   21 desert, 22 steppe tundra, 23 shrub tundra, 24 dwarf shrub tundra,
#   25 prostrate shrub tundra, 26 cushion forb/lichen/moss tundra, 27 barren,
#   28 land ice.
#
# GLCNMO codes: 1 broadleaf evergreen forest, 2 broadleaf deciduous forest,
#   3 needleleaf evergreen forest, 4 needleleaf deciduous forest, 5 mixed
#   forest, 6 tree open, 7 shrub, 8 herbaceous, 9 herbaceous with sparse
#   tree/shrub, 10 sparse vegetation, 11 cropland, 12 paddy field, 13 cropland/
#   other vegetation mosaic, 14 mangrove, 15 wetland, 16 bare (consolidated),
#   17 bare (unconsolidated), 18 urban, 19 snow/ice, 20 water.
#
# RESOLVE biome codes: 1 trop./subtrop. moist broadleaf, 2 trop./subtrop. dry
#   broadleaf, 3 trop./subtrop. conifer, 4 temp. broadleaf & mixed, 5 temp.
#   conifer, 6 boreal forests/taiga, 7 trop./subtrop. grasslands/savannas/
#   shrublands, 8 temp. grasslands/savannas/shrublands, 9 flooded grasslands,
#   10 montane grasslands/shrublands, 11 tundra, 12 Mediterranean forests/
#   woodlands/scrub, 13 deserts & xeric shrublands, 14 mangroves.
# =============================================================================
struct Scheme
    name::String
    labels::Vector{String}      # all classes; last one is "Unmatched"
    report::Vector{Int}         # scored classes, in table order
    gt::Function                # ground-truth code -> class (0 = drop)
    pred::Function              # model biome code (1–28) -> class (never 0)
end

# ---- Tree / Grass ------------------------------------------------------------
const TG_TREE_BIOMES  = Set([1:11; 15; 17; 18])
const TG_GRASS_BIOMES = Set([12, 13, 14, 16, 19, 20, 22, 23, 24, 25, 26])   # all tundra (22–26) = grass
tg_pred(v) = v in TG_TREE_BIOMES ? 1 : v in TG_GRASS_BIOMES ? 2 : 3   # 21, 27, 28 -> desert/barren/ice

# GLCNMO non-natural vegetation: removed from every grouping, like water.
const GLCNMO_NONNATURAL = Set([11, 12, 13, 18])
glcnmo_removed(v) = v == 20 || v in GLCNMO_NONNATURAL
const GLCNMO_UNMATCHED  = Set([14, 15])            # mangrove, wetland
const GLCNMO_BARREN     = Set([16, 17, 19])        # bare (consolidated/unconsolidated), snow/ice

# GLCNMO: tree = forests + tree open (1–6); grass/shrub = shrub, herbaceous,
# herbaceous with sparse tree/shrub, sparse vegetation (7–10); desert/barren/ice
# = bare, snow/ice (16, 17, 19); Unmatched = mangrove, wetland (14, 15).
tg_glcnmo(v) = glcnmo_removed(v) ? 0 : 1 <= v <= 6 ? 1 : 7 <= v <= 10 ? 2 :
               v in GLCNMO_BARREN ? 3 : v in GLCNMO_UNMATCHED ? 4 : 0

# RESOLVE: tree = forests (1–6), Mediterranean (12); grass = grasslands/
# savannas/shrublands (7–10), tundra (11); desert = deserts (13);
# Unmatched = mangroves (14).
const TG_ECO_TREE  = Set([1, 2, 3, 4, 5, 6, 12])
const TG_ECO_GRASS = Set([7, 8, 9, 10, 11])
tg_resolve(v) = v in TG_ECO_TREE ? 1 : v in TG_ECO_GRASS ? 2 : v == 13 ? 3 : v == 14 ? 4 : 0

const TG_LABELS = ["Tree", "Grass/shrub", "Desert, barren and ice", "Unmatched"]

# ---- GLCNMO forest types ----------------------------------------------------
const FT_PRED = Dict(1 => 1, 15 => 1,              # BEF (+ temp. sclerophyll woodland)
                     2 => 2, 3 => 2, 4 => 2,       # BDF (3 incl. trop. deciduous woodland)
                     5 => 3, 8 => 3, 10 => 3, 17 => 3,  # NEF (+ open conifer woodland)
                     11 => 4,                      # NDF
                     6 => 5, 7 => 5, 9 => 5)       # Mixed
ft_pred(v)   = get(FT_PRED, Int(v), 6)             # all non-forest biomes (incl. 18 boreal parkland) -> Non-forest
# GLCNMO forests 1–5 keep their type; tree open (6, no leaf type, treated as
# savanna), shrub, herbaceous, sparse vegetation, bare, snow/ice -> Non-forest;
# mangrove and wetland -> Unmatched.
ft_glcnmo(v) = glcnmo_removed(v) ? 0 : 1 <= v <= 5 ? Int(v) :
               (6 <= v <= 10 || v in GLCNMO_BARREN) ? 6 : v in GLCNMO_UNMATCHED ? 7 : 0

const FT_LABELS = ["Broadleaf evergreen", "Broadleaf deciduous", "Needleleaf evergreen",
                   "Needleleaf deciduous", "Mixed forest", "Non-forest", "Unmatched"]

# ---- RESOLVE biome types ----------------------------------------------------
const BT_GT = Dict(1=>1, 2=>1, 3=>1, 4=>2, 5=>2, 6=>2, 7=>3, 8=>4, 9=>3,
                   10=>4, 11=>5, 12=>2, 13=>6, 14=>8)   # 14 mangroves -> Unmatched
const BT_PRED = Dict(1=>1, 2=>1, 3=>1, 4=>2, 5=>2, 6=>2, 7=>2, 8=>2, 9=>2, 10=>2, 11=>2,
                     12=>3, 13=>3, 14=>4, 15=>2, 16=>3, 17=>3, 18=>3, 19=>3, 20=>4, 21=>6,
                     22=>5, 23=>5, 24=>5, 25=>5, 26=>5)  # 27 barren, 28 land ice -> Barren and ice
                     # 13 trop. xerophytic shrubland -> savanna/trop. grassland
                     # 15 temp. sclerophyll woodland -> forest
                     # 17 open conifer woodland, 18 boreal parkland -> savanna
bt_resolve(v) = get(BT_GT, Int(v), 0)
bt_pred(v)    = get(BT_PRED, Int(v), 7)

const BT_LABELS = ["Tropical forest", "Temperate and boreal forest",
                   "Savanna and tropical grassland", "Temperate grassland and shrubland",
                   "Tundra", "Desert", "Barren and ice", "Unmatched"]
# RESOLVE has no barren/ice biome: "Barren and ice" is Not tested, and BIOME4
# barren/land ice predictions count as FP for it and FN for the true class.

const SCHEMES = Dict(
    :glcnmo_tg  => Scheme("GLCNMO Tree/Grass",    TG_LABELS, [1, 2, 3],             tg_glcnmo,  tg_pred),
    :glcnmo_ft  => Scheme("GLCNMO Forest types",  FT_LABELS, [1, 2, 3, 4, 5, 6],    ft_glcnmo,  ft_pred),
    :resolve_tg => Scheme("RESOLVE Tree/Grass",   TG_LABELS, [1, 2, 3],             tg_resolve, tg_pred),
    :resolve_bt => Scheme("RESOLVE Biome types",  BT_LABELS, [2, 4, 3, 1, 5, 6, 7], bt_resolve, bt_pred),
)

const DROP_NOTE = Dict(
    :glcnmo_tg  => "GLCNMO water (20) + non-natural (11, 12, 13, 18)",
    :glcnmo_ft  => "GLCNMO water (20) + non-natural (11, 12, 13, 18)",
    :resolve_tg => "none (RESOLVE has no value outside land ecoregions)",
    :resolve_bt => "none (RESOLVE has no value outside land ecoregions)",
)

const UNMATCHED_NOTE = Dict(
    :glcnmo_tg  => "GLCNMO mangrove (14), wetland (15)",
    :glcnmo_ft  => "GLCNMO mangrove (14), wetland (15)",
    :resolve_tg => "RESOLVE mangroves (14)",
    :resolve_bt => "RESOLVE mangroves (14)",
)

# =============================================================================
# Metrics
# =============================================================================
function confusion(gt, pred, nclass)
    C = zeros(Int, nclass, nclass)                 # rows = truth, cols = prediction
    @inbounds for i in eachindex(gt)
        C[gt[i], pred[i]] += 1
    end
    return C
end

function scores(C::Matrix{Int}, report::Vector{Int})
    n  = size(C, 1)
    tp = [C[k, k] for k in 1:n]
    fp = [sum(C[:, k]) - C[k, k] for k in 1:n]
    fn = [sum(C[k, :]) - C[k, k] for k in 1:n]
    support = [sum(C[k, :]) for k in 1:n]
    f1 = [support[k] == 0 ? NaN : 2tp[k] / (2tp[k] + fp[k] + fn[k]) for k in 1:n]
    TP, FP, FN = sum(tp[report]), sum(fp[report]), sum(fn[report])
    micro = 2TP / (2TP + FP + FN)
    accuracy = sum(tp) / sum(C)
    # Unmatched cells are excluded and every prediction maps to a scored class,
    # so the matrix is closed over the scored classes and micro-F1 must equal
    # overall accuracy.
    (isnan(micro) && isnan(accuracy)) || isapprox(micro, accuracy; atol=1e-12) ||
        error("micro-F1 ($micro) ≠ accuracy ($accuracy): unscored cells leaked into the matrix")
    return (; micro, accuracy, f1, tp, fp, fn, support, C)
end

"""
Score both models on the same cells: those where both models predict a biome
(1–28) and the ground truth maps to a scored class. Removed and Unmatched
ground-truth cells are counted.
"""
function evaluate(gt_raw, b4_raw, dom_raw, s::Scheme)
    nclass    = length(s.labels)
    unmatched = nclass
    # every model biome code must map to a scored class
    for v in 1:28
        s.pred(v) in s.report || error("$(s.name): model biome $v maps to an unscored class")
    end
    gt = Int8[]; b4 = Int8[]; dm = Int8[]
    ndrop = 0                  # ground truth removed (water, non-natural, unmapped)
    nunmatched = 0             # ground truth without model counterpart
    @inbounds for i in eachindex(gt_raw)
        (1 <= b4_raw[i] <= 28 && 1 <= dom_raw[i] <= 28 && gt_raw[i] != NODATA) || continue
        g = s.gt(gt_raw[i])
        if g == 0
            ndrop += 1
            continue
        end
        if g == unmatched
            nunmatched += 1
            continue
        end
        push!(gt, g); push!(b4, s.pred(b4_raw[i])); push!(dm, s.pred(dom_raw[i]))
    end
    return (dominance = scores(confusion(gt, dm, nclass), s.report),
            biome4    = scores(confusion(gt, b4, nclass), s.report),
            ncells = length(gt), ndropped = ndrop, nunmatched = nunmatched)
end

# =============================================================================
# Run all combinations
# =============================================================================
results = Dict{Tuple{Symbol,Symbol},Any}()

for scale in (:global, :europe)
    F = FILES[scale]
    println("\n=== Loading $(scale) ===")
    b4,  grid = load_int(F.biome4...)
    dom, _    = load_int(F.dominance...; ref=grid)

    gl, _ = load_int(F.glcnmo...; ref=grid)
    results[(:glcnmo_tg, scale)] = evaluate(gl, b4, dom, SCHEMES[:glcnmo_tg])
    results[(:glcnmo_ft, scale)] = evaluate(gl, b4, dom, SCHEMES[:glcnmo_ft])
    gl = nothing

    res, _ = load_int(F.resolve...; ref=grid)
    results[(:resolve_tg, scale)] = evaluate(res, b4, dom, SCHEMES[:resolve_tg])
    results[(:resolve_bt, scale)] = evaluate(res, b4, dom, SCHEMES[:resolve_bt])
    res = nothing; b4 = nothing; dom = nothing
    GC.gc()
end

# =============================================================================
# Outputs
#   micro_f1_master_table.csv   Table 2 (micro-F1, accuracy, per-class F1, n cells)
#   micro_f1_class_detail.csv   TP/FP/FN/support/F1 for every class incl. Unmatched
#   micro_f1_confusion.csv      full confusion matrices (rows = truth)
# =============================================================================
const BLOCKS = [("GLCNMO", "Tree/Grass", :glcnmo_tg), ("GLCNMO", "Forest types", :glcnmo_ft),
                ("RESOLVE", "Tree/Grass", :resolve_tg), ("RESOLVE", "Biome types", :resolve_bt)]
const RUNS = [(:global, :dominance), (:global, :biome4), (:europe, :dominance), (:europe, :biome4)]

fmt(x) = isnan(x) ? "Not tested" : @sprintf("%.2f", x)
csvq(s) = occursin(',', s) ? "\"$s\"" : s

rows = Vector{Vector{String}}()
for (gtname, grouping, key) in BLOCKS
    s = SCHEMES[key]
    get_(sc, m) = getfield(results[(key, sc)], m)
    push!(rows, [gtname, grouping, join(s.labels[s.report], " + "), "micro-F1 (scored classes)",
                 [fmt(get_(sc, m).micro) for (sc, m) in RUNS]...])
    for k in s.report
        push!(rows, [gtname, grouping, s.labels[k], "Per-class F1",
                     [fmt(get_(sc, m).f1[k]) for (sc, m) in RUNS]...])
    end
    push!(rows, [gtname, grouping, "evaluated cells", "N cells",
                 [string(results[(key, sc)].ncells) for (sc, _) in RUNS]...])
    push!(rows, [gtname, grouping, "excluded: ground truth unmatched", "N cells",
                 [string(results[(key, sc)].nunmatched) for (sc, _) in RUNS]...])
end

header = ["Ground truth", "Grouping", "Class", "Metric",
          "Global_Dominance", "Global_BIOME4", "Europe_Dominance", "Europe_BIOME4"]

println("\n", "="^128)
println("Table 2 — micro-F1 and per-class F1 (unmatched excluded; micro-F1 = accuracy on evaluated cells)")
println("="^128)
@printf("%-8s %-13s %-34s %-26s | %-10s %-10s | %-10s %-10s\n",
        "GT", "Grouping", "Class", "Metric", "Glob Dom", "Glob B4", "Eur Dom", "Eur B4")
println("-"^128)
for r in rows
    @printf("%-8s %-13s %-34s %-26s | %-10s %-10s | %-10s %-10s\n",
            r[1], r[2], first(r[3], 34), r[4:end]...)
end
println("-"^128)
println("Ground-truth cells dropped (not evaluated):")
for (gtname, grouping, key) in BLOCKS
    @printf("  %-8s %-13s %-55s global %d / Europe %d\n", gtname, grouping, DROP_NOTE[key],
            results[(key, :global)].ndropped, results[(key, :europe)].ndropped)
end
println("Unmatched ground truth (no model counterpart; cells excluded):")
for (gtname, grouping, key) in BLOCKS
    @printf("  %-8s %-13s %s\n", gtname, grouping, UNMATCHED_NOTE[key])
end

mkpath(OUTDIR)
open(joinpath(OUTDIR, "micro_f1_master_table.csv"), "w") do io
    println(io, join(header, ","))
    foreach(r -> println(io, join(csvq.(r), ",")), rows)
end

open(joinpath(OUTDIR, "micro_f1_class_detail.csv"), "w") do io
    println(io, "Ground truth,Grouping,Scale,Model,Class,Scored,Support,TP,FP,FN,F1")
    for (gtname, grouping, key) in BLOCKS, (sc, m) in RUNS
        s = SCHEMES[key]; r = getfield(results[(key, sc)], m)
        for k in eachindex(s.labels)
            println(io, join(csvq.([gtname, grouping, string(sc), string(m), s.labels[k],
                                    string(k in s.report), string(r.support[k]), string(r.tp[k]),
                                    string(r.fp[k]), string(r.fn[k]), fmt(r.f1[k])]), ","))
        end
    end
end

open(joinpath(OUTDIR, "micro_f1_confusion.csv"), "w") do io
    println(io, "Ground truth,Grouping,Scale,Model,Truth,Predicted,Cells")
    for (gtname, grouping, key) in BLOCKS, (sc, m) in RUNS
        s = SCHEMES[key]; C = getfield(results[(key, sc)], m).C
        for i in axes(C, 1), j in axes(C, 2)
            println(io, join(csvq.([gtname, grouping, string(sc), string(m),
                                    s.labels[i], s.labels[j], string(C[i, j])]), ","))
        end
    end
end
println("\nWritten to $OUTDIR: micro_f1_master_table.csv, micro_f1_class_detail.csv, micro_f1_confusion.csv")