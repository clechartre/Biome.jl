# API Reference


## Climate Models 

```@docs
Biome.runmodel
```

## Mechanistic Model

### Base functions

```@docs
Biome.PFTClassification
Biome.assign_biome
Biome.c4photo
Biome.calcphi
Biome.constraints
Biome.competition
Biome.daily_interp!
Biome.findnpp
Biome.fire
Biome.growth
Biome.hetresp
Biome.hydrology
Biome.isotope
Biome.phenology
Biome.photosynthesis
Biome.ppeett
Biome.respiration
Biome.snow
Biome.table
```

### Niche fitness (dominance model)

```@docs
Biome.NATURAL_LIMITS
Biome.natural_range
Biome.set_natural_range!
Biome.DEFAULT_NICHE_PREDICTORS
Biome.DEFAULT_MAX_NICHE_PREDICTORS
Biome.NICHE_MARGIN
Biome.set_niche_predictors!
Biome.reset_niche_predictors!
Biome.niche_predictors
Biome.select_noncovarying_predictors
```

### BIOME4-specific functions

```@docs
BIOME4.assign_biome
```