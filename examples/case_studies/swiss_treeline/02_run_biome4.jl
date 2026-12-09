# Run BIOME4 on the study window with the GDD5 lower bounds from step 01.
#
#   julia --project=. --threads=auto 02_run_biome4.jl                  -> runs/output_parametrized.nc
#   julia --project=. --threads=auto 02_run_biome4.jl unparametrized   -> runs/output_unparametrized.nc

using Biome
include("common.jl")

const PARAMETRIZED = !("unparametrized" in ARGS)

inputs = load_inputs(; window=WINDOW)

pftlist = BIOME4.PFTClassification{Float64, Int}()
if PARAMETRIZED
    set_characteristic!(pftlist, "BorealEvergreen", :gdd5, [443.0, +Inf])
    set_characteristic!(pftlist, "BorealDeciduous", :gdd5, [873.0, +Inf])
end

setup = ModelSetup(BIOME4Model();
                   tas = inputs.tas, pr = inputs.pr, clt = inputs.clt,
                   ksat = inputs.ksat, whc = inputs.whc,
                   co2 = 378.8, pftlist)

mkpath(RUN_DIR)
execute(setup; outfile = PARAMETRIZED ? PARAM_NC : UNPARAM_NC)
