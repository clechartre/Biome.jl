"""
Calibrate the GDD5 lower bound of BorealEvergreen or BorealDeciduous against the
NFI presence/absence map (ground_truth/), outside the study window.

    julia --project=. --threads=auto 01_calibrate_gdd5.jl evergreen
    julia --project=. --threads=auto 01_calibrate_gdd5.jl deciduous

For each (param1, delta1) on a 100×100 grid (GDD5 range [param1, param1 + delta1]):
accuracy and the Bernoulli log-likelihood with the reliability estimated by ML,
    LL = N [ ε̂ log ε̂ + (1-ε̂) log(1-ε̂) ],  ε̂ = misclassified fraction.
95 % CI of param1 from a spatial block bootstrap.

Writes to data/calibration/: grid_results_<PFT>.jls, bootstrap_param1_<PFT>.jls,
grid_loglik_<PFT>.png, grid_accuracy_<PFT>.png, profile_ll_param1_<PFT>.png.
"""

using Biome
using Distributions
using Serialization
using Statistics
using CairoMakie
using Base.Threads
using Random
using StatsBase
using LogExpFunctions   # xlogx(0) = 0
include("common.jl")

const KIND = only(ARGS)
const PFT, ELEV_HARD_CUTOFF = Dict("evergreen" => ("BorealEvergreen", 1300.0),
                                   "deciduous" => ("BorealDeciduous", 1000.0))[KIND]
const GROUNDTRUTH_PATH = joinpath(@__DIR__, "ground_truth", "$(KIND)_wgs84_90m.nc")
const OUTDIR = mkpath(joinpath(DATA, "calibration"))

const PRES_OVERSAMPLE_FACTOR = 5.0
const ELEV_UPPER_CUTOFF      = 2800.0
const N_ELEV_BINS            = 20
const N_PER_BIN              = 40

# Held-out study window (removed before sampling), optional buffer in degrees
const EVAL_LON_MIN, EVAL_LON_MAX = 9.0, 9.5
const EVAL_LAT_MIN, EVAL_LAT_MAX = 46.5, 47.0
const EVAL_BUFFER            = 0.0

const GRID_N                 = 100
const PARAM1_RANGE           = range(100.0,  1800.0; length=GRID_N)
const DELTA1_RANGE           = range(50.0,   2000.0; length=GRID_N)

const BLOCK_SIZE_KM          = 10.0
const N_BOOT                 = 2000
const BOOT_SEED              = 2027

# ============================================================
# PIXEL HELPERS
# ============================================================

function extract_pixel_timeseries(r::Raster, i::Int, j::Int)
    data = r[i, j, :]
    reshape(data, 1, 1, :)
end

is_valid_series(x)      = !(any(ismissing, x[1,1,:]) ||
                             any(v -> !ismissing(v) && v == -9999, x[1,1,:]))
is_valid_groundtruth(v) = !(ismissing(v) ||
                             (v isa AbstractFloat && isnan(v)) ||
                             v == -9999)
gt_to_binary(v)::Int    = v == 0 ? 0 : 1

# ============================================================
# ELEVATION-STRATIFIED ECOTONE SAMPLING
# ============================================================

function stratified_ecotone_sample(y, ij_pairs, elevation;
                                   rng=Random.default_rng())
    @assert length(y) == length(ij_pairs) == length(elevation)

    in_window = findall(e -> ELEV_HARD_CUTOFF <= e <= ELEV_UPPER_CUTOFF, elevation)
    y_w    = y[in_window]
    ij_w   = ij_pairs[in_window]
    elev_w = elevation[in_window]

    @info "Ecotone window [$(ELEV_HARD_CUTOFF), $(ELEV_UPPER_CUTOFF)] m: " *
          "$(length(y_w)) pixels " *
          "(presence=$(count(==(1), y_w))  absence=$(count(==(0), y_w)))"

    bin_edges = range(ELEV_HARD_CUTOFF, ELEV_UPPER_CUTOFF; length=N_ELEV_BINS + 1)
    selected  = Int[]

    for b in 1:N_ELEV_BINS
        lo, hi  = bin_edges[b], bin_edges[b + 1]
        in_bin  = b < N_ELEV_BINS ?
            findall(e -> lo <= e < hi,  elev_w) :
            findall(e -> lo <= e <= hi, elev_w)

        isempty(in_bin) && continue

        pres_idx = filter(i -> y_w[i] == 1, in_bin)
        abs_idx  = filter(i -> y_w[i] == 0, in_bin)

        if isempty(pres_idx)
            n_take = min(length(abs_idx), N_PER_BIN)
            append!(selected, sample(rng, abs_idx, n_take; replace=false))
            @info "  bin $b [$(round(Int,lo))–$(round(Int,hi)) m]: " *
                  "absence-only → $n_take absences sampled"
        else
            n_total            = length(in_bin)
            pres_ratio         = length(pres_idx) / n_total
            boosted_pres_ratio = min(pres_ratio * PRES_OVERSAMPLE_FACTOR, 1.0)
            n_take_pres        = clamp(round(Int, N_PER_BIN * boosted_pres_ratio),
                                       0, length(pres_idx))
            n_take_abs         = clamp(N_PER_BIN - n_take_pres, 0, length(abs_idx))
            n_take_pres > 0 && append!(selected, sample(rng, pres_idx, n_take_pres; replace=false))
            n_take_abs  > 0 && append!(selected, sample(rng, abs_idx,  n_take_abs;  replace=false))
            @info "  bin $b [$(round(Int,lo))–$(round(Int,hi)) m]: " *
                  "mixed → $n_take_pres presences + $n_take_abs absences"
        end
    end

    unique!(selected)

    @info "Stratified ecotone sample: $(length(selected)) pixels " *
          "(presence=$(count(i -> y_w[i]==1, selected))  " *
          "absence=$(count(i -> y_w[i]==0, selected)))"

    return y_w[selected], ij_w[selected], elev_w[selected]
end

# ============================================================
# DATA PREPARATION
# ============================================================

Random.seed!(127)

@info "Loading inputs..."
const _inputs = load_inputs()

const _groundtruthflat = vec(Raster(GROUNDTRUTH_PATH, name="Band1"))

const _dims_lon    = dims(_inputs.tas, X)
const _dims_lat    = dims(_inputs.tas, Y)
const _nlon, _nlat = length(_dims_lon), length(_dims_lat)
const _ij_grid     = [Tuple(I) for I in CartesianIndices((_nlon, _nlat))]

@assert length(_groundtruthflat) == _nlon * _nlat "Ground truth grid does not match climate grid"

const _lon_vals = collect(lookup(_dims_lon))
const _lat_vals = collect(lookup(_dims_lat))

in_eval_window(i::Int, j::Int) =
    (EVAL_LON_MIN - EVAL_BUFFER <= _lon_vals[i] <= EVAL_LON_MAX + EVAL_BUFFER) &&
    (EVAL_LAT_MIN - EVAL_BUFFER <= _lat_vals[j] <= EVAL_LAT_MAX + EVAL_BUFFER)

const _valid_gt_idx_all = findall(is_valid_groundtruth, _groundtruthflat)
const _valid_gt_idx     = filter(k -> !in_eval_window(_ij_grid[k]...), _valid_gt_idx_all)

@info "Evaluation window lon [$(EVAL_LON_MIN), $(EVAL_LON_MAX)] lat " *
      "[$(EVAL_LAT_MIN), $(EVAL_LAT_MAX)] (buffer $(EVAL_BUFFER)°): " *
      "$(length(_valid_gt_idx_all) - length(_valid_gt_idx)) valid GT pixels excluded"

const _y_all        = Int[gt_to_binary(_groundtruthflat[k]) for k in _valid_gt_idx]
const _ij_pairs_all = _ij_grid[_valid_gt_idx]

@info "Valid GT pixels (calibration domain): $(length(_y_all)) " *
      "(absence=$(count(==(0),_y_all)) presence=$(count(==(1),_y_all)))"

const _elevation_raw_raster = Raster(DEM_90M)
const _elevation_resampled  = resample(_elevation_raw_raster; to=_inputs.tas, method=:bilinear)
const _elevation_raw        = vec(_elevation_resampled)[_valid_gt_idx]

const _elev_ok = findall(e -> !ismissing(e) && e != -9999, _elevation_raw)

const _y_elev        = _y_all[_elev_ok]
const _ij_elev       = _ij_pairs_all[_elev_ok]
const _elevation_all = Float64.(_elevation_raw[_elev_ok])

@info "Valid GT pixels after elevation QC: $(length(_y_elev))"

const _y_sub, _ij_sub, _elev_sub = stratified_ecotone_sample(
    _y_elev, _ij_elev, _elevation_all)

@info "Extracting climate for sampled pixels..."
const _tas_vec_sub  = [extract_pixel_timeseries(_inputs.tas, i, j) for (i,j) in _ij_sub]
const _pr_vec_sub   = [extract_pixel_timeseries(_inputs.pr, i, j) for (i,j) in _ij_sub]
const _clt_vec_sub  = [extract_pixel_timeseries(_inputs.clt,  i, j) for (i,j) in _ij_sub]
const _ksat_vec_sub = [extract_pixel_timeseries(_inputs.ksat, i, j) for (i,j) in _ij_sub]
const _whc_vec_sub  = [extract_pixel_timeseries(_inputs.whc,  i, j) for (i,j) in _ij_sub]

const _usable = findall(i ->
    is_valid_series(_tas_vec_sub[i]) &&
    is_valid_series(_pr_vec_sub[i]) &&
    is_valid_series(_clt_vec_sub[i]),
    eachindex(_y_sub))

const Y_GRID    = _y_sub[_usable]
const TAS_GRID  = _tas_vec_sub[_usable]
const PR_GRID   = _pr_vec_sub[_usable]
const CLT_GRID  = _clt_vec_sub[_usable]
const KSAT_GRID = _ksat_vec_sub[_usable]
const WHC_GRID  = _whc_vec_sub[_usable]
const N_GRID    = length(Y_GRID)

@info "After climate QC: $N_GRID pixels " *
      "($(count(==(0), Y_GRID)) zeros / $(count(==(1), Y_GRID)) ones)"
@assert N_GRID > 0 "No usable samples after subsampling"
@assert !any(((i, j),) -> in_eval_window(i, j), _ij_sub[_usable]) "Evaluation-window pixel leaked into grid sample"

# ============================================================
# FORWARD MODEL
# ============================================================

function runmodel_pixel(tas, pr, clt, ksat, whc,
                        param1::Float64, param2::Float64)::Int
    PFTList = PFTClassification([getproperty(BIOME4, Symbol(PFT))()])
    set_characteristic!(PFTList, PFT, :gdd5, [param1, param2])

    lon_r = [0.0]; lat_r = [0.0]
    T  = size(tas, 3); Ts = size(ksat, 3)

    tas_r  = Raster(tas, dims=(X(lon_r), Y(lat_r), Ti(1:T)),  name="tas")
    pr_r   = Raster(pr, dims=(X(lon_r), Y(lat_r), Ti(1:T)),  name="pr")
    clt_r  = Raster(clt,  dims=(X(lon_r), Y(lat_r), Ti(1:T)),  name="clt")
    ksat_r = Raster(ksat, dims=(X(lon_r), Y(lat_r), Ti(1:Ts)), name="Ksat")
    whc_r  = Raster(whc,  dims=(X(lon_r), Y(lat_r), Ti(1:Ts)), name="whc")

    setup = ModelSetup(BIOME4Model();
        tas=tas_r, pr=pr_r, clt=clt_r, ksat=ksat_r, whc=whc_r,
        co2=373.8, pftlist=PFTList)

    # Tuning mode: presence/absence of the PFT, no biome assignment
    output = execute(setup; pft_parametrization=true)
    return Int(output[:pft_present][1, 1, 1])
end

# ============================================================
# GRID EVALUATION
# ============================================================

loglik_grid   = fill(NaN, GRID_N, GRID_N)
accuracy_grid = fill(NaN, GRID_N, GRID_N)

# Per-pixel misclassification for every grid cell, for the block bootstrap.
# Array{Bool}, not BitArray: concurrent writes to neighbouring bits race.
wrong_tensor  = fill(false, N_GRID, GRID_N, GRID_N)

# Bernoulli log-likelihood with the reliability estimated by ML (ε̂ = 1 - acc)
ml_loglik(acc, n) = n * (xlogx(acc) + xlogx(1 - acc))

total_points = GRID_N * GRID_N
counter      = Threads.Atomic{Int}(0)

@info "Starting grid evaluation: $(GRID_N)×$(GRID_N) = $total_points points " *
      "on $(Threads.nthreads()) threads"

t_start = time()

Threads.@threads for idx in 1:total_points
    ip = (idx - 1) ÷ GRID_N + 1
    id = (idx - 1) % GRID_N + 1

    p1 = PARAM1_RANGE[ip]
    d1 = DELTA1_RANGE[id]
    p2 = p1 + d1

    acc = 0

    for i in 1:N_GRID
        pred    = runmodel_pixel(TAS_GRID[i], PR_GRID[i], CLT_GRID[i],
                                 KSAT_GRID[i], WHC_GRID[i], p1, p2)
        correct = (pred == Y_GRID[i])
        acc    += Int(correct)
        wrong_tensor[i, ip, id] = !correct
    end

    accuracy_grid[ip, id] = acc / N_GRID
    loglik_grid[ip, id]   = ml_loglik(acc / N_GRID, N_GRID)

    c = Threads.atomic_add!(counter, 1) + 1
    if c % 500 == 0
        elapsed = time() - t_start
        rate    = c / elapsed
        eta     = (total_points - c) / rate
        @info "  $c / $total_points  ($(round(rate; digits=1)) pts/s, " *
              "ETA $(round(Int, eta)) s)"
    end
end

@info "Grid evaluation complete in $(round(time() - t_start; digits=1)) s"

# ============================================================
# SAVE RAW RESULTS
# ============================================================

results = (;
    param1_range  = collect(PARAM1_RANGE),
    delta1_range  = collect(DELTA1_RANGE),
    loglik_grid,
    accuracy_grid,
    wrong_tensor,
    y = Y_GRID,
    n = N_GRID,
    ij = _ij_sub[_usable],
    eval_window = (lon=(EVAL_LON_MIN, EVAL_LON_MAX),
                   lat=(EVAL_LAT_MIN, EVAL_LAT_MAX),
                   buffer=EVAL_BUFFER))

serialize(joinpath(OUTDIR, "grid_results_$(PFT).jls"), results)
@info "Raw grid results saved."

# ============================================================
# IDENTIFY OPTIMUM
# ============================================================

best_idx = argmax(loglik_grid)
best_p1  = PARAM1_RANGE[best_idx[1]]
best_d1  = DELTA1_RANGE[best_idx[2]]
best_ll  = loglik_grid[best_idx]
best_acc = accuracy_grid[best_idx]

# Grid-cell count that reaches the maximum: the log-likelihood depends only on
# the number of correct pixels, so the maximum is often a plateau, not a point.
n_tied_max = count(==(best_ll), loglik_grid)

@info "Maximum-likelihood estimate (MLE; no prior specified, so not a MAP): " *
      "$n_tied_max grid cell(s) share the maximum. First: " *
      "param1 = $(round(best_p1; digits=1))  " *
      "delta1 = $(round(best_d1; digits=1))  " *
      "(GDD5_hi = $(round(best_p1 + best_d1; digits=1)))  " *
      "loglik = $(round(best_ll; digits=2))  " *
      "accuracy = $(round(100*best_acc; digits=1))%"

# ============================================================
# PROFILE LIKELIHOOD FOR param1  (marginalise over delta1)
# ============================================================

profile_ll = vec(maximum(loglik_grid; dims=2))

# ============================================================
# SPATIAL BLOCK BOOTSTRAP CI FOR param1
# ============================================================
# Pixels are grouped into BLOCK_SIZE_KM square blocks; whole blocks are
# resampled with replacement, so neighboring (dependent) pixels stay together.
# Each replicate re-selects param1 from the stored misclassification tensor
# (no new BIOME4 runs).

ij_used = _ij_sub[_usable]
lon_s   = [_lon_vals[i] for (i, _) in ij_used]
lat_s   = [_lat_vals[j] for (_, j) in ij_used]
x_km    = (lon_s .- minimum(lon_s)) .* 111.32 .* cosd(mean(lat_s))
y_km    = (lat_s .- minimum(lat_s)) .* 110.57
keys_b  = [(floor(Int, x / BLOCK_SIZE_KM), floor(Int, y / BLOCK_SIZE_KM)) for (x, y) in zip(x_km, y_km)]
blocks  = [findall(==(k), keys_b) for k in unique(keys_b)]

# param1 minimizing misclassification (= ML estimate), profiled over delta1
best_p1_from(nw) = PARAM1_RANGE[argmin(vec(minimum(nw; dims=2)))]

boot_rng   = MersenneTwister(BOOT_SEED)
theta_boot = map(1:N_BOOT) do _
    idx = reduce(vcat, sample(boot_rng, blocks, length(blocks); replace=true))
    best_p1_from(dropdims(sum(@view(wrong_tensor[idx, :, :]); dims=1); dims=1))
end

ci_lo, ci_hi = quantile(theta_boot, [0.025, 0.975])

@info "param1 95% spatial block-bootstrap CI: [$(round(ci_lo; digits=1)), " *
      "$(round(ci_hi; digits=1))] degree-days  " *
      "($(length(blocks)) blocks of $(BLOCK_SIZE_KM) km, $N_BOOT replicates; " *
      "grid step $(round(step(PARAM1_RANGE); digits=1)))"

serialize(joinpath(OUTDIR, "bootstrap_param1_$(PFT).jls"),
          (; theta_boot, ci = (ci_lo, ci_hi), block_size_km = BLOCK_SIZE_KM,
             n_blocks = length(blocks), n_boot = N_BOOT))

# ============================================================
# PLOT
# ============================================================

CairoMakie.set_theme!(fontsize=18, font="Times New Roman")

function make_heatmap(zmat, param1_range, delta1_range, title_str,
                      colormap, best_ip, best_id, outpath)
    fig = Figure(size=(900, 720), backgroundcolor=:white)
    ax  = Axis(fig[1, 1];
        title          = title_str,
        xlabel         = "GDD5_low  (param1, degree-days)",
        ylabel         = "δ  (delta1, degree-days)",
        xticklabelfont = "Times New Roman",
        yticklabelfont = "Times New Roman")

    hm = heatmap!(ax, param1_range, delta1_range, zmat; colormap=colormap)
    Colorbar(fig[1, 2], hm; width=18)

    scatter!(ax, [param1_range[best_ip]], [delta1_range[best_id]];
             color=:white, strokecolor=:black,
             strokewidth=2.5, markersize=18, marker=:star5,
             label="Maximum-likelihood estimate")
    axislegend(ax; position=:rt, framevisible=true)

    save(outpath, fig)
    @info "Saved: $outpath"
end

make_heatmap(loglik_grid,
             collect(PARAM1_RANGE), collect(DELTA1_RANGE),
             "Log-likelihood surface — $(PFT)\n(param1 = GDD5_low,  param2 = param1 + δ)",
             :viridis,
             best_idx[1], best_idx[2],
             joinpath(OUTDIR, "grid_loglik_$(PFT).png"))

make_heatmap(accuracy_grid,
             collect(PARAM1_RANGE), collect(DELTA1_RANGE),
             "Accuracy surface — $(PFT)",
             :magma,
             best_idx[1], best_idx[2],
             joinpath(OUTDIR, "grid_accuracy_$(PFT).png"))

# ── Profile likelihood plot ───────────────────────────────────────────────
fig_prof = Figure(size=(800, 480), backgroundcolor=:white)
ax_prof  = Axis(fig_prof[1, 1];
    xlabel = "GDD5_low  (param1, degree-days)",
    ylabel = "Profile log-likelihood",
    title  = "Profile likelihood — $(PFT)")

vspan!(ax_prof, [ci_lo], [ci_hi]; color=(:steelblue, 0.2),
       label="95% block-bootstrap CI")
lines!(ax_prof, collect(PARAM1_RANGE), profile_ll;
       color=:black, linewidth=2.5)
scatter!(ax_prof, [PARAM1_RANGE[argmax(profile_ll)]], [maximum(profile_ll)];
         color=:white, strokecolor=:black, strokewidth=2, markersize=14)
vlines!(ax_prof, [ci_lo, ci_hi];
        color=:steelblue, linestyle=:dot, linewidth=1.5)
axislegend(ax_prof; framevisible=false)

save(joinpath(OUTDIR, "profile_ll_param1_$(PFT).png"), fig_prof)
@info "Saved: profile_ll_param1_$(PFT).png"
