using Distributions
using Statistics

abstract type AbstractEvergreenPFT  <: AbstractPFT end
abstract type AbstractNeedleleafEvergreenPFT  <: AbstractEvergreenPFT end
abstract type AbstractBroadleafEvergreenPFT  <: AbstractEvergreenPFT end

abstract type AbstractDeciduousPFT  <: AbstractPFT end
abstract type AbstractNeedleleafDeciduousPFT  <: AbstractDeciduousPFT end
abstract type AbstractBroadleafDeciduousPFT  <: AbstractDeciduousPFT end

abstract type AbstractGrassPFT  <: AbstractPFT end
abstract type AbstractC3GrassPFT     <: AbstractGrassPFT end
abstract type AbstractC4GrassPFT   <: AbstractGrassPFT end

@kwdef mutable struct PFTCharacteristics{T<:Real,U<:Int}
    name::String = "Default"
    phenological_type::U = 1
    max_min_canopy_conductance::T = 0.0
    Emax::T = 1.0
    sw_drop::T = 0.0
    sw_appear::T = 0.0
    root_fraction_top_soil::T = 0.0
    leaf_longevity::T = 0.0
    GDD5_full_leaf_out::T = 1.0
    GDD0_full_leaf_out::T = 1.0
    sapwood_respiration::U = 1
    optratioa::T = 1.0
    kk::T = 1.0
    c4::Bool = false
    threshold::T = 0.0
    t0::T = 0.0
    tcurve::T = 1.0
    respfact::T = 1.0
    allocfact::T = 0.0
    grass::Bool = false
    constraints::NamedTuple = (
        tcm   = [-Inf, +Inf], 
        tmin   = [-Inf, +Inf], 
        gdd5   = [-Inf, +Inf],
        gdd0  = [-Inf, +Inf], 
        twm   = [-Inf, +Inf], 
        maxdepth  = [-Inf, +Inf],
        swb   = [-Inf, +Inf]
    )
    dominance_factor::U = 5
    minimum_lai::T = 0.0
end

mutable struct PFTState{T<:Real,U<:Int}
    present::Bool
    fitness::T
    greendays::U
    firedays::T
    mwet::Vector{T}
    npp::T
    lai::T
end

# Default constructor with type parameters
PFTState{T,U}() where {T<:Real,U<:Int} = PFTState{T,U}(false, T(0.0), U(0), T(0.0), zeros(T, 12), T(0.0), T(0.0))

# Convenience constructor for Float64,Int defaults
PFTState(c::PFTCharacteristics{T,U}) where {T,U} = PFTState{T,U}()
PFTState(pft::AbstractPFT) = PFTState(pft.characteristics)
PFTState() = PFTState()

const BASE_DEFAULTS = Dict{DataType, NamedTuple}(
    AbstractNeedleleafEvergreenPFT => (
            name                    = "NeedleleafEvergreenBase",
            phenological_type       = 1,           # evergreen
            max_min_canopy_conductance = 0.35,
            Emax                    = 4.7,
            root_fraction_top_soil  = 0.7,
            leaf_longevity          = 28.0,
            sapwood_respiration     = 1,
            optratioa               = 0.85,
            kk                      = 0.5,
            threshold               = 0.38,
            t0                      = 1.5,
            tcurve                  = 0.85,
            respfact                = 2.0,
            allocfact               = 1.2,
            constraints = (
                tcm   = [-45, +Inf],
                tmin   = [-Inf, +Inf],
                gdd5   = [750, 6000],
                gdd0  = [-Inf, +Inf],
                twm   = [-Inf, +Inf],
                maxdepth  = [-Inf, +Inf],
                swb   = [40.0, +Inf]
            ),
            dominance_factor = 2,
            minimum_lai = 0
        ),
    AbstractBroadleafEvergreenPFT => (
            name                    = "BroadleafEvergreenBase",
            phenological_type       = 1,           # evergreen
            max_min_canopy_conductance = 0.35,
            Emax                    = 7.0,
            root_fraction_top_soil  = 0.68,
            leaf_longevity          = 18.0,
            sapwood_respiration     = 1,
            optratioa               = 0.85,
            kk                      = 0.65,
            threshold               = 0.33,
            t0                      = 7.5,
            tcurve                  = 1.0,
            respfact                = 1.1,
            allocfact               = 1.1,
            constraints = (
                tcm   = [-32.5, +Inf],
                tmin   = [-25.0, +Inf],
                gdd5   = [1200, +Inf],
                gdd0  = [-Inf, +Inf],
                twm   = [10.0, +Inf],
                maxdepth  = [-Inf, +Inf],
                swb   = [40.0, +Inf]
            ),
            dominance_factor = 2,
            minimum_lai = 0
        ),
    AbstractNeedleleafDeciduousPFT => (
            name                    = "NeedleleafDeciduousBase",
            phenological_type       = 2,                   # deciduous
            max_min_canopy_conductance = 0.8,        # average of 0.2–0.8
            Emax                    = 6.5,                               # typical value for needleleaf
            sw_drop                 = -99.9,                            # as used in deciduous
            sw_appear               = -99.9,
            root_fraction_top_soil  = 0.83,            # moderate rooting
            leaf_longevity          = 24.0,                   # in months (1 year)
            GDD5_full_leaf_out      = 200.0,              # earlier onset than evergreen
            GDD0_full_leaf_out      = -99.9,                # default
            sapwood_respiration     = 1,                 
            optratioa               = 0.9,                         # moderate photosynthetic efficiency
            kk                      = 0.4,                                 # light extinction coefficient
            c4                      = false,
            threshold               = 0.33,
            t0                      = 0.0,                                 # same as other trees
            tcurve                  = 0.8,
            respfact                = 4.0,
            allocfact               = 1.2,
            grass                   = false,
            constraints = (
                tcm  = [-Inf, 5.0],
                tmin  = [-Inf, -15.0],
                gdd5  = [300, 1600],
                gdd0 = [-Inf, +Inf],
                twm  = [-Inf, 21.0],
                maxdepth = [-Inf, +Inf],
                swb  = [40.0, +Inf]
            ),
            dominance_factor = 2,
            minimum_lai = 0
    ),
    AbstractBroadleafDeciduousPFT => (
        name                    = "BroadleafDeciduousBase",
        phenological_type       = 2,           # deciduous
        max_min_canopy_conductance = 0.80,
        Emax                    = 10.0,
        root_fraction_top_soil  = 0.75,
        leaf_longevity          = 13.0,
        GDD5_full_leaf_out      = 200.0,
        sapwood_respiration     = 1,
        optratioa               = 0.87,
        kk                      = 0.6,
        threshold               = 0.3,   
        t0                      = 4.0,
        tcurve                  = 1.0,
        respfact                = 2.6,
        allocfact               = 1.2,
        constraints = (
            tcm   = [-Inf, +Inf],
            tmin   = [-Inf, +Inf],
            gdd5   = [1000, 8000],
            gdd0  = [-Inf,+Inf],
            twm   = [-Inf,+Inf],
            maxdepth  = [-Inf,+Inf],
            swb   = [40.0,+Inf]
        ),
        dominance_factor = 2,
        minimum_lai = 1.5
    ),
    AbstractC3GrassPFT => (
        name                       = "C3GrassBase",
        phenological_type          = 3,
        max_min_canopy_conductance = 0.8,
        Emax                       = 6.5,
        sw_drop                    = 0.2,
        sw_appear                  = 0.3,
        leaf_longevity             = 8.0,
        root_fraction_top_soil      = 0.83,
        GDD0_full_leaf_out         = 100.0,   # as BIOME4 C3/C4 temperate grass
        sapwood_respiration        = 2,
        optratioa                  = 0.65,
        kk                         = 0.4,
        c4                         = false,
        threshold                  = 0.4,
        tcurve                     = 1.0,
        respfact                   = 1.6,
        allocfact                  = 1.0,
        grass                      = true,
        constraints = (
            tcm  = [-Inf, Inf],
            tmin  = [-Inf, Inf],
            gdd5  = [-Inf, Inf],
            gdd0 = [-Inf, Inf],
            twm  = [-Inf, Inf],
            maxdepth = [-Inf, Inf],
            swb  = [10.0, Inf]
        ),
        dominance_factor = 5,
        minimum_lai = 0.4
    ),
    AbstractC4GrassPFT => (
        name                       = "C4GrassBase",
        phenological_type          = 3,
        max_min_canopy_conductance = 0.8,
        Emax                       = 8.0,
        sw_drop                    = 0.2,
        sw_appear                  = 0.3,
        root_fraction_top_soil      = 0.57,   
        leaf_longevity             = 10.0,
        sapwood_respiration        = 2,
        optratioa                  = 0.65,
        kk                         = 0.4,
        c4                         = true,
        threshold                  = 0.4,
        t0                         = 10.0,
        tcurve                     = 1.0,  
        respfact                   = 0.8,
        allocfact                  = 1.0,
        grass                      = true,
        constraints = (
            tcm  = [-Inf, Inf],
            tmin  = [-3.0, Inf],
            gdd5  = [-Inf, Inf],
            gdd0 = [-Inf, Inf],
            twm  = [10.0, Inf],
            maxdepth = [-Inf, Inf],
            swb  = [10.0, Inf]
        ),
        dominance_factor = 5,
        minimum_lai = 0.4
    )
)

function base_pft(::Type{P}; kwargs...) where {P<:AbstractPFT}
    defaults = BASE_DEFAULTS[P]
    merged = merge(defaults, kwargs)
    reals = filter(x->x isa Real, values(merged))
    ints = filter(x->x isa Integer, values(merged))
    T = isempty(reals) ? Float64 : promote_type(map(typeof, reals)...)
    U = isempty(ints)  ? Int     : promote_type(map(typeof, ints)...)
    return PFTCharacteristics{T,U}(; merged...)
end

@kwdef mutable struct NeedleleafEvergreenPFT{T<:Real,U<:Int} <: AbstractNeedleleafEvergreenPFT
    characteristics :: PFTCharacteristics{T,U}
end

function NeedleleafEvergreenPFT(c::PFTCharacteristics{T,U}) where {T,U}
    NeedleleafEvergreenPFT{T,U}(c)
end
function NeedleleafEvergreenPFT(; kwargs...)
    c = base_pft(AbstractNeedleleafEvergreenPFT; kwargs...)
    NeedleleafEvergreenPFT(c)
end

@kwdef mutable struct BroadleafEvergreenPFT{T<:Real,U<:Int} <: AbstractBroadleafEvergreenPFT
    characteristics :: PFTCharacteristics{T,U}
end

function BroadleafEvergreenPFT(c::PFTCharacteristics{T,U}) where {T,U}
    BroadleafEvergreenPFT{T,U}(c)
end
function BroadleafEvergreenPFT(; kwargs...)
    c = base_pft(AbstractBroadleafEvergreenPFT; kwargs...)
    BroadleafEvergreenPFT(c)
end

@kwdef mutable struct BroadleafDeciduousPFT{T<:Real,U<:Int} <: AbstractBroadleafDeciduousPFT
    characteristics :: PFTCharacteristics{T,U}
end

function BroadleafDeciduousPFT(c::PFTCharacteristics{T,U}) where {T,U}
    BroadleafDeciduousPFT{T,U}(c)
end
function BroadleafDeciduousPFT(; kwargs...)
    c = base_pft(AbstractBroadleafDeciduousPFT; kwargs...)
    BroadleafDeciduousPFT(c)
end

@kwdef mutable struct NeedleleafDeciduousPFT{T<:Real,U<:Int} <: AbstractNeedleleafDeciduousPFT
    characteristics :: PFTCharacteristics{T,U}
end

function NeedleleafDeciduousPFT(c::PFTCharacteristics{T,U}) where {T,U}
    NeedleleafDeciduousPFT{T,U}(c)
end
function NeedleleafDeciduousPFT(; kwargs...)
    c = base_pft(AbstractNeedleleafDeciduousPFT; kwargs...)
    NeedleleafDeciduousPFT(c)
end


@kwdef mutable struct C3GrassPFT{T<:Real,U<:Int} <: AbstractC3GrassPFT
    characteristics :: PFTCharacteristics{T,U}
end

function C3GrassPFT(c::PFTCharacteristics{T,U}) where {T,U}
    C3GrassPFT{T,U}(c)
end
function C3GrassPFT(; kwargs...)
    c = base_pft(AbstractC3GrassPFT; kwargs...)
    C3GrassPFT(c)
end

@kwdef mutable struct C4GrassPFT{T<:Real,U<:Int} <: AbstractC4GrassPFT
    characteristics :: PFTCharacteristics{T,U}
end

function C4GrassPFT(c::PFTCharacteristics{T,U}) where {T,U}
    C4GrassPFT{T,U}(c)
end
function C4GrassPFT(; kwargs...)
    c = base_pft(AbstractC4GrassPFT; kwargs...)
    C4GrassPFT(c)
end


struct Default{T<:Real,U<:Int} <: AbstractPFT
    characteristics::PFTCharacteristics{T,U}
end

function Default(c::PFTCharacteristics{T,U}) where {T,U}
    Default{T,U}(c)
end
function Default(; kwargs...)
    c = PFTCharacteristics(; kwargs...)
    Default(c)
end

struct None{T<:Real,U<:Int} <: AbstractPFT
    characteristics::PFTCharacteristics{T,U}
end

function None(c::PFTCharacteristics{T,U}) where {T,U}
    None{T,U}(c)
end
function None(; kwargs...)
    c = PFTCharacteristics(; kwargs...)
    None(c)
end


"""
Structure that holds the PFTs passed together to the model.  
The PFTs will be evaluated by the mechanistic model and put into competition
to determine the dominant biome.
"""
struct PFTClassification{T<:Real,U<:Int} <: AbstractPFTList
    pft_list::Vector{AbstractPFT}
end


function PFTClassification(pfts::Vector{P} ) where P<:AbstractPFT
    isempty(pfts) && return PFTClassification()
    T = typeof(pfts[1].characteristics).parameters[1]
    U = typeof(pfts[1].characteristics).parameters[2]
    return PFTClassification{T,U}(pfts)
end

function PFTClassification(p1::AbstractPFT, rest::AbstractPFT...)
    PFTClassification([p1; rest])
end

function PFTClassification{T,U}() where {T<:Real,U<:Int}
    PFTClassification{T,U}([
        NeedleleafEvergreenPFT{T,U}(),
        BroadleafEvergreenPFT{T,U}(),
        NeedleleafDeciduousPFT{T,U}(),
        BroadleafDeciduousPFT{T,U}(),
        C3GrassPFT{T,U}(),
        C4GrassPFT{T,U}(),
        Default{T,U}(),
        None{T,U}()
    ])
end

# default, infer types via the vector‐based constructor
PFTClassification() = PFTClassification([
    NeedleafEvergreenPFT(),
    BroadleafEvergreenPFT(),
    NeedleleafDeciduousPFT(),
    BroadleafDeciduousPFT(),
    C3GrassPFT(),
    C4GrassPFT(),
    Default(),
    None()
])

function get_characteristic(pft::AbstractPFT, prop::Symbol)
    if hasproperty(pft.characteristics, prop)
        return getproperty(pft.characteristics, prop)
    else
        throw(ArgumentError("`$(prop)` is not a PFTCharacteristics field"))
    end
end

@inline function dist_to_interval(x::T, lo::T, hi::T) where {T<:Real}
    if x < lo
        return lo - x
    elseif x > hi
        return x - hi
    else
        return 0.0
    end
end

function choose_softness(lo::T, hi::T; frac::T = T(0.25)) where {T<:Real}
    isfinite(lo) && isfinite(hi) && hi > lo ||
        throw(ArgumentError("softness requires a finite, non-empty interval"))
    return frac * (hi - lo)
end

"""
    NATURAL_LIMITS

Natural range `(lower, upper)` of each niche predictor (0.5/99.5 % land
quantiles, 1981–2010). Required for every niche predictor.
"""
const NATURAL_LIMITS = Dict{Symbol,Tuple{Float64,Float64}}(
    :tcm      => (-38.3, 26.5),
    :tmin     => (-63.5, 17.1),
    :gdd5     => (0.0, 8938.9),
    :gdd0     => (0.0, 10763.9),
    :twm      => (-30.5, 37.3),
    :maxdepth => (0.0, 1849.4),
    :tpr      => (2.8, 6000.9),
)

"""
    natural_range(x; quantiles = (0.005, 0.995), fill_value = -9999)

0.5/99.5 % quantiles of `x`, ignoring missing, non-finite and `fill_value`.
"""
function natural_range(x; quantiles = (0.005, 0.995), fill_value = -9999)
    v = Float64[xi for xi in x if !ismissing(xi) && isfinite(xi) && xi != fill_value]
    isempty(v) && throw(ArgumentError("no valid values to compute a natural range"))
    lo, hi = quantile(v, collect(quantiles))
    hi > lo || throw(ArgumentError("natural range is empty: ($lo, $hi)"))
    return (lo, hi)
end

"""
    set_natural_range!(var, range)

Register the natural range of `var`, from a `(lower, upper)` tuple or its values.
"""
function set_natural_range!(var::Symbol, range)
    lo, hi = range isa Tuple ? Float64.(range) : natural_range(range)
    hi > lo || throw(ArgumentError("natural range of `$var` must satisfy lower < upper, got ($lo, $hi)"))
    NATURAL_LIMITS[var] = (lo, hi)
    return NATURAL_LIMITS[var]
end

"""
    NICHE_MARGIN

Decline-zone width as a fraction of the PFT's own range of a predictor (0.2).
"""
const NICHE_MARGIN = 0.2

"""
    DEFAULT_NICHE_PREDICTORS

Default niche predictors in priority order: `(:tcm, :twm, :gdd5, :tmin)` for
trees, `:gdd0` in place of `:gdd5` for grasses.
"""
const DEFAULT_NICHE_PREDICTORS = (
    trees   = (:tcm, :twm, :gdd5, :tmin),
    grasses = (:tcm, :twm, :gdd0, :tmin),
)

"""
    DEFAULT_MAX_NICHE_PREDICTORS

Default maximum number of niche predictors per PFT (3).
"""
const DEFAULT_MAX_NICHE_PREDICTORS = 3

const NICHE_PREDICTORS = Dict{Symbol,Tuple{Vararg{Symbol}}}(
    :trees => DEFAULT_NICHE_PREDICTORS.trees,
    :grasses => DEFAULT_NICHE_PREDICTORS.grasses,
)

function check_natural_range(var::Symbol)
    var == :swb && throw(ArgumentError("`swb` is a presence filter and cannot be a niche predictor"))
    haskey(NATURAL_LIMITS, var) || throw(ArgumentError(
        "niche predictor `$var` has no natural range: register it with " *
        "`set_natural_range!(:$var, values_or_(lo, hi))` or " *
        "`ModelSetup(...; natural_ranges = (; $var = raster))`"))
    return var
end

function _predictor_tuple(predictors)
    predictors isa Symbol && return (predictors,)
    return Tuple(unique(Symbol.(collect(predictors))))
end

"""
    set_niche_predictors!(; trees = nothing, grasses = nothing, add = ())

Replace the tree and/or grass predictor sets, or `add` predictors to both.
"""
function set_niche_predictors!(; trees = nothing, grasses = nothing, add = ())
    new_trees = isnothing(trees) ? NICHE_PREDICTORS[:trees] : _predictor_tuple(trees)
    new_grasses = isnothing(grasses) ? NICHE_PREDICTORS[:grasses] : _predictor_tuple(grasses)
    extra = _predictor_tuple(add)
    new_trees = _predictor_tuple((new_trees..., extra...))
    new_grasses = _predictor_tuple((new_grasses..., extra...))
    foreach(check_natural_range, (new_trees..., new_grasses...))
    NICHE_PREDICTORS[:trees] = new_trees
    NICHE_PREDICTORS[:grasses] = new_grasses
    return (trees = new_trees, grasses = new_grasses)
end

"""
    reset_niche_predictors!()

Restore [`DEFAULT_NICHE_PREDICTORS`](@ref).
"""
reset_niche_predictors!() = set_niche_predictors!(
    trees = DEFAULT_NICHE_PREDICTORS.trees,
    grasses = DEFAULT_NICHE_PREDICTORS.grasses,
)

# A predictor shapes the fitness of a PFT only if the PFT bounds it.
function is_bounded(pft::AbstractPFT, key::Symbol)
    cons = get_characteristic(pft, :constraints)
    haskey(cons, key) || return false
    bounds = cons[key]
    length(bounds) == 2 || return false
    lo, hi = bounds
    return hi > lo && (isfinite(lo) || isfinite(hi))
end

"""
    niche_predictors(pft; predictors = nothing)

The active (or given) predictors that `pft` has a finite bound on.
"""
function niche_predictors(pft::AbstractPFT; predictors = nothing)
    grass = get_characteristic(pft, :grass)
    candidates = if isnothing(predictors)
        NICHE_PREDICTORS[grass ? :grasses : :trees]
    elseif predictors isa NamedTuple
        _predictor_tuple(getproperty(predictors, grass ? :grasses : :trees))
    else
        _predictor_tuple(predictors)
    end
    foreach(check_natural_range, candidates)
    return Tuple(key for key in candidates if is_bounded(pft, key))
end

"""
    niche_z2(var, x, lo, hi; width = nothing)

Squared standardized distance `(d / (w/2))²` of `x` to the core of the niche,
with a decline zone of width `w` inside each finite bound (default
`NICHE_MARGIN` of the PFT's own range).
"""
function niche_z2(var::Symbol, x::T, lo::T, hi::T; width = nothing) where {T<:Real}
    hi > lo || return zero(T)
    finite_lo, finite_hi = isfinite(lo), isfinite(hi)
    (finite_lo || finite_hi) || return zero(T)
    w = if !isnothing(width)
        T(width)
    elseif finite_lo && finite_hi
        T(NICHE_MARGIN) * (hi - lo)
    elseif haskey(NATURAL_LIMITS, var)
        nlo, nhi = NATURAL_LIMITS[var]
        T(NICHE_MARGIN) * (finite_lo ? T(nhi) - lo : hi - T(nlo))
    else
        zero(T)
    end
    w > zero(T) || return zero(T)
    d = if finite_lo && finite_hi
        w = min(w, (hi - lo) / T(2))
        max(lo + w - x, x - (hi - w), zero(T))
    elseif finite_lo                    # [lo, +Inf): decline towards lo
        max(lo + w - x, zero(T))
    else                                # (-Inf, hi]: decline towards hi
        max(x - (hi - w), zero(T))
    end
    return (d / (w / T(2)))^2
end

# Variance inflation factor of column `j` of `X`: 1 / (1 - R²) of the
# regression of predictor j on all the others (with intercept).
function _vif(X::AbstractMatrix{Float64}, j::Int)
    y = X[:, j]
    sstot = sum(abs2, y .- mean(y))
    sstot > 0 || return 1.0
    A = hcat(ones(size(X, 1)), X[:, setdiff(axes(X, 2), j)])
    r2 = 1 - sum(abs2, y - A * (A \ y)) / sstot
    return r2 >= 1 - 1e-12 ? Inf : 1 / (1 - r2)
end

_finite_sides(bounds, p::Symbol) =
    (isnothing(bounds) || !haskey(bounds, p)) ? (false, false) :
    (isfinite(bounds[p][1]), isfinite(bounds[p][2]))

"""
    select_noncovarying_predictors(samples; predictors = keys(samples),
                                   threshold = 10, bounds = nothing,
                                   cover_threshold = 0.7, by_order = false)

Stepwise VIF screening: drop the highest-VIF predictor (or with `by_order`, the
last in priority) whose bounds are covered by a covarying remaining one.
"""
function select_noncovarying_predictors(
    samples::NamedTuple;
    predictors = Tuple(keys(samples)),
    threshold::Real = 10.0,
    bounds = nothing,
    cover_threshold::Real = 0.7,
    by_order::Bool = false,
)
    threshold >= 1 || throw(ArgumentError("VIF threshold must be at least 1"))
    0 <= cover_threshold <= 1 || throw(ArgumentError("cover_threshold must be between 0 and 1"))

    selected = collect(_predictor_tuple(predictors))
    length(selected) < 2 && return Tuple(selected)
    columns = [Float64.(collect(getproperty(samples, p))) for p in selected]
    n = minimum(length, columns)
    X = reduce(hcat, (c[1:n] for c in columns))
    X = X[vec(all(isfinite, X; dims = 2)), :]
    # Too few cells to estimate the covariation: keep everything.
    size(X, 1) > length(selected) + 1 || return Tuple(selected)

    sd = vec(std(X; dims = 1))
    R = [sd[i] > 0 && sd[j] > 0 ? cor(X[:, i], X[:, j]) : (i == j ? 1.0 : 0.0)
         for i in axes(X, 2), j in axes(X, 2)]

    function covered(j, keep)
        isnothing(bounds) && return true
        lo_j, hi_j = _finite_sides(bounds, selected[j])
        for (finite, side) in ((lo_j, 1), (hi_j, 2))
            finite || continue
            any(keep) do k
                k == j && return false
                r = R[j, k]
                abs(r) >= cover_threshold || return false
                _finite_sides(bounds, selected[k])[r > 0 ? side : 3 - side]
            end || return false
        end
        return true
    end

    keep = collect(axes(X, 2))
    while length(keep) > 1
        vifs = [_vif(X[:, keep], i) for i in eachindex(keep)]
        droppable = [i for i in eachindex(keep)
                     if vifs[i] > threshold && covered(keep[i], keep)]
        isempty(droppable) && break
        # keep is in priority order, so the last droppable has the lowest priority
        deleteat!(keep, by_order ? last(droppable) : droppable[argmax(vifs[droppable])])
    end
    return Tuple(selected[keep])
end

"""
    dominance_environment_mv(pft; predictors = nothing, widths = nothing,
                             minval = 0.01, env...)

Niche fitness `f = max(exp(-½ Σ zⱼ²), minval)` of `pft` for `env`.
"""
function dominance_environment_mv(
    pft::AbstractPFT;
    predictors = nothing,
    widths = nothing,
    minval = nothing,
    kwargs...
)
    cons = get_characteristic(pft, :constraints)
    isempty(kwargs) && throw(ArgumentError("at least one environmental predictor is required"))
    selected = isnothing(predictors) ?
        Tuple(Iterators.take(niche_predictors(pft), DEFAULT_MAX_NICHE_PREDICTORS)) :
        _predictor_tuple(predictors)
    available = filter(predictor -> haskey(kwargs, predictor), selected)
    T = isempty(available) ? Float64 : promote_type(map(predictor -> typeof(kwargs[predictor]), available)...)
    minval = isnothing(minval) ? T(0.01) : convert(T, minval)
    d2 = zero(T)
    for var in selected
        haskey(kwargs, var) || continue
        x = convert(T, kwargs[var])
        haskey(cons, var) || continue
        lo = T(cons[var][1])
        hi = T(cons[var][2])
        width = isnothing(widths) ? nothing : get(widths, var, nothing)
        d2 += niche_z2(var, x, lo, hi; width = width)
    end

    value = exp(-T(0.5) * d2)
    return max(value, T(minval))
end

"""
    change_type(x, Tnew::Type; Unew::Type=Int)

Recursively convert all numeric fields and nested structs within `x` to use
the new numeric type `Tnew`, preserving structure and field names.
If the structure is parametric (e.g. `PFTClassification{T,U}`), it returns
a new instance of the same type but with `{Tnew, Unew}`.

This is useful in initialization to make sure that the PFTList has the same 
datatype as the input Rasters
"""
function change_type(x, Tnew::Type; Unew::Type=Int)
    if x isa Number
        return convert(Tnew, x)
    elseif x isa AbstractVector
        return [change_type(el, Tnew; Unew=Unew) for el in x]
    elseif x isa NamedTuple
        return NamedTuple{keys(x)}(change_type.(values(x), Tnew; Unew=Unew))
    elseif fieldcount(typeof(x)) > 0
        # If it's a composite struct, rebuild it
        vals = [change_type(getfield(x, f), Tnew; Unew=Unew) for f in fieldnames(typeof(x))]
        if length(typeof(x).parameters) == 2 &&
           typeof(x).parameters[1] <: Real &&
           typeof(x).parameters[2] <: Int
            newT = typeof(x).name.wrapper{Tnew, Unew}
            return newT(vals...)
        else
            return typeof(x)(vals...)
        end
    else
        return x
    end
end
