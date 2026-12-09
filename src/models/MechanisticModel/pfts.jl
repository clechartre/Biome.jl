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

Natural range `(lower, upper)` of each niche predictor: the 0.5 and 99.5 %
quantiles over land cells of the 1981–2010 climatology (see
`examples/compute_natural_limits.jl`). Used only to set the width of the
decline zone next to finite bounds. To give a custom predictor a soft edge,
pass its range to `ModelSetup(...; natural_ranges = (; myvar = myvar_raster))`
(see [`natural_range`](@ref)).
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

Natural range `(lower, upper)` of a predictor: the 0.5 and 99.5 % quantiles of
its values `x` (a `Raster` or any array). Missing, non-finite and `fill_value`
entries (e.g. ocean cells) are ignored.

```julia
natural_range(sand_raster)      # -> (2.1, 93.4)
```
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

Register the natural range of predictor `var` in [`NATURAL_LIMITS`](@ref).
`range` is either a `(lower, upper)` tuple or the predictor's values (a
`Raster` or array), from which [`natural_range`](@ref) is computed. Usually
called through the `natural_ranges` keyword of `ModelSetup`.
"""
function set_natural_range!(var::Symbol, range)
    lo, hi = range isa Tuple ? Float64.(range) : natural_range(range)
    hi > lo || throw(ArgumentError("natural range of `$var` must satisfy lower < upper, got ($lo, $hi)"))
    NATURAL_LIMITS[var] = (lo, hi)
    return NATURAL_LIMITS[var]
end

"""
    ONE_SIDED_ZONE

Width of the decline zone next to each finite bound, as a fraction of the
predictor's natural range (default 0.05). Suitability is 1 outside the zones
and declines towards the bound inside them (for two-sided intervals the zone is
capped at half the interval). Set with `Biome.ONE_SIDED_ZONE[] = 0.05`.
"""
const ONE_SIDED_ZONE = Ref(0.05)

has_niche_shape(key::Symbol, lo, hi) =
    hi > lo && (
        (isfinite(lo) && isfinite(hi)) ||
        ((isfinite(lo) || isfinite(hi)) && haskey(NATURAL_LIMITS, key))
    )

function niche_predictors(pft::AbstractPFT)
    return Tuple(
        key for (key, bounds) in pairs(get_characteristic(pft, :constraints))
        if key != :swb &&
           length(bounds) == 2 &&
           has_niche_shape(key, bounds[1], bounds[2])
    )
end

"""
    niche_z2(var, x, lo, hi)

Squared standardized distance of `x` to the optimal part of the niche of one
predictor (without the dominance factor).

Every finite bound gets a soft edge inside the admissible interval: a decline
zone of width `w = ONE_SIDED_ZONE[] * natural range` next to the bound, with
`s = w / 2` so that the bound sits 2 widths from the zone edge. Between the
zones (or beyond the zone, on an open side) the distance is 0.

- Two finite bounds: `w` is capped at half the interval, so for narrow
  intervals the two zones meet in the middle and the kernel reduces to a
  Gaussian centred on the interval with width `0.25 (hi - lo)`. Predictors
  without a natural limit always use that centred form.
- One finite bound: decline towards that bound only.
- No finite bound: 0.
"""
function niche_z2(var::Symbol, x::T, lo::T, hi::T) where {T<:Real}
    hi > lo || return zero(T)
    if isfinite(lo) && isfinite(hi)
        half = (hi - lo) / T(2)
        w = haskey(NATURAL_LIMITS, var) ?
            min(T(ONE_SIDED_ZONE[] * (NATURAL_LIMITS[var][2] - NATURAL_LIMITS[var][1])), half) : half
        d = max(lo + w - x, x - (hi - w), zero(T))
        return (d / (w / T(2)))^2
    end
    haskey(NATURAL_LIMITS, var) || return zero(T)
    nlo, nhi = NATURAL_LIMITS[var]
    w = T(ONE_SIDED_ZONE[] * (nhi - nlo))
    w > zero(T) || return zero(T)
    s = w / T(2)
    if isfinite(lo)                     # [lo, +Inf): decline towards lo
        d = max(lo + w - x, zero(T))
    elseif isfinite(hi)                 # (-Inf, hi]: decline towards hi
        d = max(x - (hi - w), zero(T))
    else
        return zero(T)
    end
    return (d / s)^2
end

function select_noncollinear_predictors(
    samples::NamedTuple;
    predictors = Tuple(keys(samples)),
    threshold::Real = 0.7,
    retention::Symbol = :most_informative,
)
    0.0 <= threshold <= 1.0 || throw(ArgumentError("threshold must be between 0 and 1"))
    retention == :most_informative ||
        throw(ArgumentError("retention must be :most_informative"))

    selected = collect(predictors)
    variances = Dict{Symbol,Float64}()
    values = Dict{Symbol,Vector{Float64}}()
    for predictor in selected
        raw = collect(getproperty(samples, predictor))
        finite_values = Float64[x for x in raw if isfinite(x)]
        values[predictor] = finite_values
        variances[predictor] = length(finite_values) > 1 ? var(finite_values) : 0.0
    end

    i = 1
    while i < length(selected)
        j = i + 1
        while j <= length(selected)
            first_predictor, second_predictor = selected[i], selected[j]
            common = collect(zip(values[first_predictor], values[second_predictor]))
        if length(common) < 2
            j += 1
            continue
        end
        first_values = first.(common)
        second_values = last.(common)
        if variances[first_predictor] == 0.0 || variances[second_predictor] == 0.0
            j += 1
            continue
        end
        if abs(cor(first_values, second_values)) >= threshold
            drop = variances[first_predictor] >= variances[second_predictor] ?
                   second_predictor : first_predictor
            filter!(predictor -> predictor != drop, selected)
            if drop == first_predictor
                i -= 1
                break
            end
        end
            j += 1
        end
        i += 1
    end
    return Tuple(selected)
end

function dominance_environment_mv(
    pft::AbstractPFT;
    predictors = nothing,
    minval = nothing,
    kwargs...
)
    cons = get_characteristic(pft, :constraints)
    isempty(kwargs) && throw(ArgumentError("at least one environmental predictor is required"))
    selected = isnothing(predictors) ? niche_predictors(pft) : Tuple(predictors)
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

        # The dominance factor sets how steeply fitness declines away from
        # the optimal part of the niche (larger = more specialised). It also
        # divides the competition score in competition.jl.
        d2 += get_characteristic(pft, :dominance_factor) * niche_z2(var, x, lo, hi)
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
