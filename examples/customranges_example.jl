"""
Toy example: the BIOMEDominance model with extra inputs and new PFT ranges.

Same climate and soil inputs as biome4modelexample.jl, plus four topsoil
variables from the same soil file. It shows the three ways to use a range:

1. change an existing range        (a built-in constraint, e.g. tmin)
2. add a presence filter            (a new constraint: present / absent only)
3. add a niche predictor            (a new constraint that also shapes the
                                     suitability, with a decline zone of 20 %
                                     of the PFT's own range on the grid)

Then it compares the result with the default run.
"""

using Biome
using Rasters

tempfile = ""
precfile = ""
cltfile = ""
soilfile = ""

tas_raster = Raster(tempfile, name="temp")
pr_raster = Raster(precfile, name="prec")
clt_raster = Raster(cltfile, name="sun")
sun_raster = copy(clt_raster)
sun_raster .= ifelse.(coalesce.(clt_raster, -9999) .!= -9999, 100 .- coalesce.(clt_raster, -9999), -9999)
ksat_raster = Raster(soilfile, name="Ksat")
whc_raster = Raster(soilfile, name="whc")

# Any raster passed to ModelSetup becomes an input, under the keyword's name.
# A 2D (lon × lat) raster gives one value per cell; take the top soil layer.
# All four are mass/volume fractions (0–1).
sand_raster = Raster(soilfile, name="sand")[:, :, 1]   # sand content
clay_raster = Raster(soilfile, name="clay")[:, :, 1]   # clay content
soc_raster  = Raster(soilfile, name="soc")[:, :, 1]    # soil organic carbon
cfvo_raster = Raster(soilfile, name="cfvo")[:, :, 1]   # coarse fragments (stones)

bounds = X(-10 .. 30), Y(35 .. 70)   # Europe: a small region, runs in seconds

default_setup = ModelSetup(BIOMEDominanceModel();
                           tas = tas_raster, pr = pr_raster, clt = sun_raster,
                           ksat = ksat_raster, whc = whc_raster,
                           co2 = 373.8,
                           pftlist = BIOME4.PFTClassification())
default_output = execute(default_setup; bounds = bounds)

# add_constraint!(pftlist, "PFT name", variable, (lower, upper)) adds a range,
# or replaces it if the PFT already has one. Use -Inf / Inf for an open side.
PFTList = BIOME4.PFTClassification()

# 1. Change an existing range: frost tolerance of temperate broadleaved
#    evergreens, tmin from (-8, 5) to (-5, 5) °C
add_constraint!(PFTList, "TemperateBroadleavedEvergreen", :tmin, (-5.0, 5.0))

# 2. Presence filters: new constraints that are not niche predictors only
#    switch a PFT on or off
add_constraint!(PFTList, "TemperateDeciduous", :cfvo, (0.0, 0.25))   # not on very stony soils
add_constraint!(PFTList, "C3C4WoodyDesert", :clay, (0.0, 0.45))      # not on heavy clays

# 3. Niche predictors: new constraints that also shape the suitability once
#    added to the predictor set below
add_constraint!(PFTList, "CoolConifer", :sand, (0.0, 0.6))           # declines towards 60 % sand
add_constraint!(PFTList, "BorealEvergreen", :soc, (0.02, Inf))       # declines on low-carbon soils

# Add sand and soc to the candidate niche predictors of every PFT. They come
# last in priority, after (tcm, twm, gdd5/gdd0, tmin). A PFT only uses those
# it has a bound on, so only the two PFTs above are affected.
set_niche_predictors!(add = (:sand, :soc))

setup = ModelSetup(BIOMEDominanceModel();
                   tas = tas_raster, pr = pr_raster, clt = sun_raster,
                   ksat = ksat_raster, whc = whc_raster,
                   sand = sand_raster, clay = clay_raster,      # extra inputs
                   soc = soc_raster, cfvo = cfvo_raster,
                   co2 = 373.8,
                   pftlist = PFTList,
                   # CoolConifer already has 3 predictors (the default cap), so
                   # raise the cap or sand would be screened out
                   max_niche_predictors = 5)

# output = execute(setup; bounds = bounds)
# or write a file: 
execute(setup; bounds = bounds, outfile = "output_customranges.nc")
