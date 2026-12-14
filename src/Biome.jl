"""
    Biome

A Julia module for climate-based biome modeling.

This module provides implementations of various biome classification models and 
plant functional type (PFT) characterization systems. It includes both mechanistic
and empirical approaches for modeling vegetation patterns and climate-vegetation
relationships.
"""

module Biome

__precompile__(false)

# Core abstract types
include("pfts.jl")
include("biomes.jl")
include("abstractmodel.jl")

# Constants (must be loaded early for other modules to use)
include("models/MechanisticModel/constants.jl")
using .Constants

# PFT definitions and classifications
include("models/MechanisticModel/pfts.jl")
include("models/MechanisticModel/biomes.jl")

# Core mechanistic model components
include("models/MechanisticModel/utils.jl")
include("models/MechanisticModel/climdata.jl")
include("models/MechanisticModel/constraints.jl")
include("models/MechanisticModel/growth.jl")
include("models/MechanisticModel/findnpp.jl")
include("models/MechanisticModel/phenology.jl")
include("models/MechanisticModel/ppeett.jl")
include("models/MechanisticModel/snow.jl")
include("models/MechanisticModel/soiltemp.jl")
include("models/MechanisticModel/competition.jl")
include("models/MechanisticModel/table.jl")

# Growth subroutines
include("models/MechanisticModel/growth_subroutines/daily.jl")
include("models/MechanisticModel/growth_subroutines/c4photo.jl")
include("models/MechanisticModel/growth_subroutines/calcphi.jl")
include("models/MechanisticModel/growth_subroutines/fire.jl")
include("models/MechanisticModel/growth_subroutines/hetresp.jl")
include("models/MechanisticModel/growth_subroutines/hydrology.jl")
include("models/MechanisticModel/growth_subroutines/isotope.jl")
include("models/MechanisticModel/growth_subroutines/photosynthesis.jl")
include("models/MechanisticModel/growth_subroutines/respiration.jl")

# Main BIOME4 model (after all dependencies)
include("models/MechanisticModel/mechanisticmodel.jl")
include("models/MechanisticModel/BIOME4/pfts.jl")
import .BIOME4

# Climatic envelope models
include("models/ClimaticEnvelope/koppenbiomes.jl")
include("models/ClimaticEnvelope/thornthwaitebiomes.jl")
include("models/ClimaticEnvelope/trollpaffenbiomes.jl")
include("models/ClimaticEnvelope/wissmannbiomes.jl")

include("biomedriver.jl")
using .BiomeDriver


# Export all necessary types and functions
export AbstractPFTList, AbstractPFTCharacteristics, AbstractPFT, AbstractBIOME4PFT,
       AbstractBiomeCharacteristics, AbstractBiome, AbstractBiomeList, PFTCharacteristics,

       # Model Types
       ClimateModel, MechanisticModel, 
       BaseModel, BiomeModel, BIOMEDominanceModel, WissmannModel, BIOME4Model, 
       ThornthwaiteModel, KoppenModel, TrollPaffenModel,
       BIOME4,
       
       # Constants
       T, P0, CP, T0, G, M, R0,
       QEFFC3, DRESPC3, DRESPC4, ABS1, TETA, SLO2, JTOE, OPTRATIO,
       KO25, KC25, TAO25, CMASS, KCQ10, KOQ10, TAOQ10,
       TWIGLOSS, TUNE, LEAFRESP, MAXTEMP,
       LN, Y0, M10, P1, STEMCARBON,
       E0, TREF, TEMP0,
       A, ES, A1, B3, B,

       # Growth subroutines
       GrowthWorkspace,
       
       # Original PFT types and functions
        PFTClassification, Default, None, get_characteristic, PFTState, dominance_environment_mv,
        niche_predictors, select_noncovarying_predictors, NATURAL_LIMITS, NICHE_MARGIN,
        natural_range, set_natural_range!, DEFAULT_NICHE_PREDICTORS, DEFAULT_MAX_NICHE_PREDICTORS,
        set_niche_predictors!, reset_niche_predictors!,
        change_type,
        AbstractEvergreenPFT, AbstractNeedleleafEvergreenPFT,  AbstractBroadleafEvergreenPFT,
        AbstractDeciduousPFT, AbstractNeedleleafDeciduousPFT, AbstractBroadleafDeciduousPFT,
        AbstractC4GrassPFT, AbstractC3GrassPFT, AbstractGrassPFT,

        # BasePFTs
        NeedleleafEvergreenPFT,  BroadleafEvergreenPFT,
        DeciduousPFT, NeedleleafDeciduousPFT, BroadleafDeciduousPFT,
        C4GrassPFT, C3GrassPFT, 

        # Biomes
        NeedleleafEvergreenForest, BroadleafEvergreenForest,
        MixedForest, NeedleleafDeciduousForest, BroadleafDeciduousForest,
        C3Grassland, C4Grassland, HotandColdDesert,

       # Functions
       get_biome_characteristic, add_constraint!, climdata, competition, constraints, daily_interp!, findnpp,
       phenology, ppeett, snow, soiltemp, safe_exp, safe_round_to_int, set_characteristic!, 
       c4photo, calcphi, fire, hetresp, hydrology, isotope, photosynthesis, respiration, table, 
       compare_c3_c4_npp, determine_c4_and_optratio, initialize_arrays, unpack_namedtuple_climate,
       growth, assign_biome,
       
       # Main functions
       runmodel,
       
       # Constants instances
       NONE_INSTANCE, DEFAULT_INSTANCE,

       # Driver functions
       ModelSetup, execute

end # Module