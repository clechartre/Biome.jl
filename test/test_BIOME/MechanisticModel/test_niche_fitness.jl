using Test

struct FitnessMockPFT <: AbstractPFT
    characteristics::PFTCharacteristics
end

function fitness_environment(value)
    (
        tcm = value,
        tmin = value,
        gdd5 = value,
        gdd0 = value,
        twm = value,
        maxdepth = value,
    )
end

function fitness_value(pft, value)
    env = fitness_environment(value)
    dominance_environment_mv(
        pft;
        tcm = env.tcm,
        tmin = env.tmin,
        gdd5 = env.gdd5,
        gdd0 = env.gdd0,
        twm = env.twm,
        maxdepth = env.maxdepth,
    )
end

@testset "Niche fitness" begin
    # Default candidates: tcm, twm, gdd5 (trees) / gdd0 (grasses), tmin,
    # kept only where the PFT bounds them.
    all_bounded = (
        tcm = [-30.0, 10.0], tmin = [-40.0, 5.0], gdd5 = [500.0, Inf],
        gdd0 = [600.0, Inf], twm = [-Inf, 25.0], maxdepth = [-Inf, 100.0],
        swb = [-Inf, 50.0],
    )
    tree_pft = FitnessMockPFT(PFTCharacteristics(constraints = all_bounded))
    grass_pft = FitnessMockPFT(PFTCharacteristics(constraints = all_bounded, grass = true))
    @test DEFAULT_NICHE_PREDICTORS.trees == (:tcm, :twm, :gdd5, :tmin)
    @test DEFAULT_NICHE_PREDICTORS.grasses == (:tcm, :twm, :gdd0, :tmin)
    @test niche_predictors(tree_pft) == (:tcm, :twm, :gdd5, :tmin)
    @test niche_predictors(grass_pft) == (:tcm, :twm, :gdd0, :tmin)
    @test niche_predictors(tree_pft; predictors = (:tmin, :gdd5)) == (:tmin, :gdd5)
    # Without a screened set the fitness uses the first DEFAULT_MAX_NICHE_PREDICTORS
    # bounded candidates: tmin (4th) does not shape it, unless asked for.
    @test DEFAULT_MAX_NICHE_PREDICTORS == 3
    near_tmin_bound = (tcm = -10.0, twm = 0.0, gdd5 = 5000.0, tmin = 4.9, maxdepth = 0.0)
    @test dominance_environment_mv(tree_pft; near_tmin_bound...) == 1.0
    @test dominance_environment_mv(tree_pft; predictors = (:tmin,), near_tmin_bound...) < 1.0
    @test niche_predictors(grass_pft; predictors = (trees = (:tcm,), grasses = (:gdd0,))) == (:gdd0,)

    # Helper: replace or extend the sets; custom predictors need a natural range
    try
        set_niche_predictors!(trees = (:tcm, :twm, :gdd5), grasses = (:tcm, :twm, :gdd0))
        @test set_niche_predictors!(add = (:maxdepth,)).trees == (:tcm, :twm, :gdd5, :maxdepth)
        @test niche_predictors(grass_pft) == (:tcm, :twm, :gdd0, :maxdepth)
        set_niche_predictors!(trees = (:tmin, :gdd5))
        @test niche_predictors(tree_pft) == (:tmin, :gdd5)
        @test niche_predictors(grass_pft) == (:tcm, :twm, :gdd0, :maxdepth)
        @test_throws ArgumentError set_niche_predictors!(add = (:moisture,))
        @test_throws ArgumentError set_niche_predictors!(add = (:swb,))
        @test niche_predictors(tree_pft) == (:tmin, :gdd5)   # unchanged on error
        @test_throws ArgumentError niche_predictors(tree_pft; predictors = (:moisture,))
    finally
        reset_niche_predictors!()
    end
    @test niche_predictors(tree_pft) == (:tcm, :twm, :gdd5, :tmin)

    # Predictors outside the active set do not shape the fitness
    custom_pft = FitnessMockPFT(PFTCharacteristics(constraints = (
        tcm = [-Inf, Inf], moisture = [0.0, 10.0], gdd5 = [-Inf, Inf], swb = [-Inf, Inf],
    )))
    @test niche_predictors(custom_pft) == ()
    @test dominance_environment_mv(custom_pft; tcm = 0.0, gdd5 = 0.0, moisture = 0.0) == 1.0

    # Covariation screening (stepwise VIF)
    x = collect(range(-8.0, 5.0; length = 200))
    wiggle = sin.(1:200)
    samples = (
        tmin = x,
        gdd5 = 2000 .+ 250 .* x .+ 50 .* wiggle,   # r ≈ 0.99 with tmin
        twm  = 15 .+ 3 .* cos.(3 .* (1:200)),      # unrelated
    )
    # Without bounds: plain VIF, one of the covarying pair goes
    kept = select_noncovarying_predictors(samples; threshold = 10)
    @test length(kept) == 2 && :twm in kept
    @test select_noncovarying_predictors(samples; threshold = 1e6) == (:tmin, :gdd5, :twm)
    # by_order: of the covarying pair, the one listed first stays
    @test select_noncovarying_predictors(samples; threshold = 10, by_order = true) == (:tmin, :twm)
    @test select_noncovarying_predictors(samples; predictors = (:gdd5, :tmin, :twm),
                                         threshold = 10, by_order = true) == (:gdd5, :twm)
    # Bounds on opposite sides of the shared axis (gdd5 cold, tmin warm):
    # both are kept so the fitness declines at both edges
    opposite = (tmin = [-Inf, 5.0], gdd5 = [1200.0, Inf], twm = [-Inf, Inf])
    @test select_noncovarying_predictors(samples; threshold = 10, bounds = opposite) ==
          (:tmin, :gdd5, :twm)
    # Same side (both cold): the redundant one is dropped
    same = (tmin = [-8.0, Inf], gdd5 = [1200.0, Inf], twm = [-Inf, Inf])
    kept = select_noncovarying_predictors(samples; threshold = 10, bounds = same)
    @test length(kept) == 2 && :twm in kept
    # Negative covariation flips the side: a warm bound on -tmin covers a cold one on gdd5
    neg = (ntmin = -x, gdd5 = samples.gdd5)
    @test select_noncovarying_predictors(neg; threshold = 10,
        bounds = (ntmin = [-Inf, 8.0], gdd5 = [1200.0, Inf])) |> length == 1
    @test select_noncovarying_predictors(neg; threshold = 10,
        bounds = (ntmin = [-5.0, Inf], gdd5 = [1200.0, Inf])) == (:ntmin, :gdd5)
    # A two-sided bound is dropped only if both of its sides are covered:
    # tmin bounds both edges, so gdd5 (cold edge only) is the redundant one
    @test select_noncovarying_predictors(samples; threshold = 10,
        bounds = (tmin = [-8.0, 5.0], gdd5 = [1200.0, Inf], twm = [-Inf, Inf])) ==
          (:tmin, :twm)

    # Decline zone: NICHE_MARGIN (20 %) of the PFT's own range. Without a model
    # grid the own range is the interval itself (two finite bounds) or the
    # bound to the end of the natural range (one open side).
    @test NICHE_MARGIN == 0.2
    finite_constraints = (
        tcm = [0.0, 4.0],   # w = 0.2 * 4 = 0.8
        tmin = [-Inf, Inf],
        gdd5 = [-Inf, Inf],
        gdd0 = [-Inf, Inf],
        twm = [-Inf, Inf],
        maxdepth = [-Inf, Inf],
    )
    finite_pft = FitnessMockPFT(PFTCharacteristics(constraints = finite_constraints))

    @test fitness_value(finite_pft, 2.0) == 1.0
    @test fitness_value(finite_pft, 0.8) == 1.0                      # edge of the zone
    @test fitness_value(finite_pft, 0.4) ≈ exp(-0.5)                 # half-way into it
    @test fitness_value(finite_pft, 0.0) ≈ exp(-2.0)                 # at the bound
    @test fitness_value(finite_pft, 0.5) ≈ fitness_value(finite_pft, 3.5)

    # The dominance class does not enter the suitability (only the score NPP·f/D)
    low_factor_pft = FitnessMockPFT(PFTCharacteristics(
        constraints = finite_constraints, dominance_factor = 1))
    high_factor_pft = FitnessMockPFT(PFTCharacteristics(
        constraints = finite_constraints, dominance_factor = 8))
    for v in (0.0, 0.4, 2.0)
        @test fitness_value(high_factor_pft, v) == fitness_value(low_factor_pft, v)
    end

    # One-sided bound: flat beyond a zone of 20 % of [bound, natural upper limit]
    lower_bounded_pft = FitnessMockPFT(PFTCharacteristics(constraints = (
        tcm = [0.0, Inf], tmin = [-Inf, Inf], gdd5 = [-Inf, Inf],
        gdd0 = [-Inf, Inf], twm = [-Inf, Inf], maxdepth = [-Inf, Inf],
    )))
    w_tcm = 0.2 * (NATURAL_LIMITS[:tcm][2] - 0.0)
    @test fitness_value(lower_bounded_pft, 0.0) ≈ exp(-2.0)          # at the bound
    @test fitness_value(lower_bounded_pft, w_tcm / 2) ≈ exp(-0.5)    # half-way into the zone
    @test fitness_value(lower_bounded_pft, w_tcm) == 1.0             # edge of the zone
    @test fitness_value(lower_bounded_pft, 10.0 * w_tcm) == 1.0      # open side stays flat

    # Wide two-sided interval: plateau between the two edge zones (w = 6)
    wide_pft = FitnessMockPFT(PFTCharacteristics(constraints = (
        tcm = [-30.0, 0.0], tmin = [-Inf, Inf], gdd5 = [-Inf, Inf],
        gdd0 = [-Inf, Inf], twm = [-Inf, Inf], maxdepth = [-Inf, Inf],
    )))
    @test fitness_value(wide_pft, -15.0) == 1.0                      # middle
    @test fitness_value(wide_pft, -24.0) == 1.0                      # edge of lower zone
    @test fitness_value(wide_pft, -30.0) ≈ exp(-2.0)                 # lower bound
    @test fitness_value(wide_pft, 0.0) ≈ exp(-2.0)                   # upper bound

    unconstrained_pft = FitnessMockPFT(PFTCharacteristics())
    @test fitness_value(unconstrained_pft, 10_000.0) == 1.0

    one_sided_pft = FitnessMockPFT(PFTCharacteristics(constraints = (
        tcm = [0.0, Inf],    # w = 0.2 * 26.5  = 5.3
        tmin = [-Inf, Inf],
        gdd5 = [-Inf, Inf],
        gdd0 = [-Inf, Inf],
        twm = [-Inf, 15.0],  # w = 0.2 * 45.5 = 9.1
        maxdepth = [-Inf, Inf],
    )))
    @test niche_predictors(one_sided_pft) == (:tcm, :twm)
    @test fitness_value(one_sided_pft, 5.5) == 1.0                   # outside both zones
    @test fitness_value(one_sided_pft, 15.0) ≈ exp(-2.0)             # at the twm bound

    # Custom predictor outside the active set: presence filter only
    custom_one_sided = FitnessMockPFT(PFTCharacteristics(constraints = (
        moisture = [0.0, Inf], swb = [-Inf, Inf],
    )))
    @test niche_predictors(custom_one_sided) == ()
    @test dominance_environment_mv(custom_one_sided; moisture = 0.0) == 1.0

    # ...but it gets a soft edge once its natural range is registered
    lo, hi = natural_range([-9999.0, NaN, missing, collect(0.0:1.0:100.0)...])
    @test lo ≈ 0.5 && hi ≈ 99.5
    moisture_pft = FitnessMockPFT(PFTCharacteristics(constraints = (
        moisture = [0.0, Inf], swb = [-Inf, Inf],
    )))
    try
        @test set_natural_range!(:moisture, (0.0, 100.0)) == (0.0, 100.0)
        set_niche_predictors!(trees = (:moisture,))
        @test niche_predictors(moisture_pft) == (:moisture,)
        @test dominance_environment_mv(moisture_pft; moisture = 0.0) ≈ exp(-2.0)
        @test dominance_environment_mv(moisture_pft; moisture = 50.0) == 1.0
        @test_throws ArgumentError set_natural_range!(:moisture, (1.0, 1.0))
    finally
        reset_niche_predictors!()
        delete!(NATURAL_LIMITS, :moisture)
    end

    # Widths from the model grid (the PFT's own range) override the fallback
    bounded_pft = FitnessMockPFT(PFTCharacteristics(constraints = (
        tcm = [0.0, Inf], twm = [-Inf, 15.0], gdd5 = [-Inf, Inf],
    ), dominance_factor = 6))
    @test Biome.niche_z2(:tcm, 0.0, 0.0, Inf; width = 4.0) ≈ 4.0      # at the bound: (w/(w/2))^2
    @test Biome.niche_z2(:tcm, 4.0, 0.0, Inf; width = 4.0) == 0.0     # edge of the zone
    @test Biome.niche_z2(:tcm, 1.0, 0.0, 4.0; width = 10.0) ≈ Biome.niche_z2(:tcm, 1.0, 0.0, 4.0; width = 2.0)  # capped at half
    w = Dict(:tcm => 4.0, :twm => 3.0)
    @test dominance_environment_mv(bounded_pft; widths = w, tcm = 0.0, twm = 5.0) ≈ exp(-2.0)  # whatever D
    @test dominance_environment_mv(bounded_pft; widths = w, tcm = 2.0, twm = 5.0) ≈ exp(-0.5)
    @test dominance_environment_mv(bounded_pft; widths = w, tcm = 10.0, twm = 15.0) ≈ exp(-2.0)
    @test Biome.niche_spec_kwargs(nothing) == (;)
    @test Biome.niche_spec_kwargs((:tcm,)) == (; predictors = (:tcm,))
end
