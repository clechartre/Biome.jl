# Model Setup — BiomeDriver

This guide shows how to configure and run **BiomeDriver.ModelSetup** for different model types (Base/BIOME4, Dominance, and climate classification models), what inputs are required, and what outputs to expect.

> Works with: `Biome` (models + PFTs) and `Rasters` (IO & grids)

Here is a [link to the Rasters.jl documentation](https://rafaqz.github.io/Rasters.jl/dev/)

---

## 1) Quick start

```julia
using Biome
using Rasters

# Load rasters
tas_r = Raster("/path/to/tas.nc", name="tas")
pr_r = Raster("/path/to/pr.nc", name="pr")

# Minimal example (Köppen model)
setup = ModelSetup(KoppenModel(); tas=tas_r, pr=pr_r)
execute(setup; outfile="output_Koppen.nc")
```

---

## 2) What `ModelSetup` does

`ModelSetup` holds everything needed to run a model on a grid:

* `model::BiomeModel` — which model you want to run (e.g., `BaseModel()`, `BIOMEDominanceModel()`, `KoppenModel()`)
* `lon, lat` — coordinates auto-extracted from your **tas** raster
* `co2::Real` — atmospheric CO₂ (optional, only used in the mechanistic models; defaults to 378.0)
* `rasters::NamedTuple` — your environmental inputs (any keyword set to a `Raster`)
* `pftlist` — a `PFTClassification` or `BIOME4.PFTClassification` (optional, only used in the mechanistic models; default depends on model), this holds the PFTs you want to pass to the model
* `biome_assignment::Function` — override biome mapping (optional)
* `int_type`, `float_type` — numeric types (optional)

The driver slices the domain (using `bounds` in the `execute()` function), processes in chunks, resumes from an existing NetCDF if found, and writes outputs per model schema.
* Provide coordstring in a Rasters.jl compatible syntax such as ` X(-180 .. 180), Y(-90 .. 90)`

---

## 3) Required inputs by model

All rasters must share **the same grid, ordering, and resolution**. Missing values are unified to `-9999.0` internally.

### A) Base / BIOME4 family

`BaseModel`, `BIOME4Model`, `BIOMEDominanceModel`

**Required:**

* `tas` (`Raster`) — temperature climatology (time or monthly band last dim)
* `pr` (`Raster`) — precipitation climatology

**Common optional (model- or PFT-dependent):**

* `clt` (cloudiness)
* `ksat` (saturated hydraulic conductivity)
* `whc` (water holding capacity)
* other custom covariates (e.g., `tmin`, `gdd0`, `maxdepth`, …)
* `natural_ranges` (`NamedTuple`, `BIOMEDominanceModel` only) — natural range of custom covariates used as niche predictors, given as a raster (0.5–99.5 % quantiles are taken) or a `(lower, upper)` tuple, e.g. `natural_ranges = (; sand = sand_r)`. See [BIOME4 dominance](./biome4.md).


**Units**: ensure inputs make biophysical sense for your PFT rules. You can transform units prior to setup, e.g.:

```julia
# Example: scale precipitation ×10, invert sunshine to cloudiness
# In this example, we make sure we do not transform the NoValueData -9999
pr_r .= ifelse.(coalesce.(pr_r, -9999) .!= -9999, 10 .* coalesce.(pr_r, -9999), -9999)
cloud_r .= ifelse.(coalesce.(sun_r, -9999) .!= -9999, 100 .- coalesce!(sun_r, -9999), -9999)
```

**CO₂:** `co2` value as a Float (e.g., `373.8`, `324.0`).

**PFT list:**

* If omitted:

  * Will default to `BIOME4.PFTClassification()` 

* Can pass a custom `PFTClassification([...])` initialized with [PFTs](./pfts.md)

**Outputs created:**

* `biome` (`Int16`, dims: `lon,lat`)
* `optpft` (`Int16`, dims: `lon,lat`)
* `npp` (`Float64`, dims: `lon,lat,pft`) — size `num_pfts + 1`

### B) Climate classification models

`WissmannModel`, `KoppenModel`, `ThornthwaiteModel`, `TrollPfaffenModel`

**Required:**

* `tas` (`Raster`)
* `pr` (`Raster`)

**Outputs:**

* `WissmannModel` → `climate_zone` (`lon,lat`)
* `KoppenModel` → `koppen_class` (`lon,lat`)
* `ThornthwaiteModel` → `temperature_zone`, `moisture_zone` (`lon,lat`)
* `TrollPfaffenModel` → `troll_zone` (`lon,lat`)

---

## 4) Input raster expectations

* Require climatologies for environmental inputs. The inputs should be of dimensions `[X, Y, 12]`.
* Dimensions are taken from the **`temp`** raster to build `lon` and `lat`; all rasters must align exactly.
* Use `name="varname"` when loading to set the key (e.g., `name="tas"`).

* Missing values: Anything `missing` is converted to `-9999.0`.

---

## 5) Selecting the domain (`bounds`)

* Do not specify bounds to process the full grid (default).
* Or pass `X(lon_min .. lon_max), Y(lat_min .. latmax)` (e.g., `"-180/0/-90/90"`).
* The driver maps those to array indices even if latitude is descending.

```julia
alldata = X(-180 .. 180, Y(-90 .. 90))
execute(setup; bounds = alldata, outfile = "subset.nc")
```

---

## 6) Examples Base model with custom PFT constraints and biome assignment
See the section on PFTs to get more info on how to modify existing PFTs and add constraints. 

```julia
using Biome, Rasters

# Load
tas_r = Raster(".../tas_1981-2010.nc", name="tas")
pr_r = Raster(".../pr_1981-2010.nc", name="pr")
clt_r  = Raster(".../sun_1981-2010.nc",  name="sun")
ksat_r = Raster(".../soils_55km.nc",      name="Ksat")
whc_r  = Raster(".../soils_55km.nc",      name="whc")

# Optional extra covariate
test_r = Raster(".../tas_1981-2010.nc", name="tas")[:, :, 1]  # single-band example

# Define PFT list and constraints
pfts = PFTClassification([
    NeedleleafEvergreenPFT(), BroadleafEvergreenPFT(),
    NeedleleafDeciduousPFT(), BroadleafDeciduousPFT(),
    C3GrassPFT(), C4GrassPFT()
])
add_constraint!(pfts.pft_list[1], :test, (-5.0, 10.0))
add_constraint!(pfts.pft_list[2], :test, (0.0, 5.0))
# ...

# (Optional) custom biome mapping
function my_biome_assign(pft::AbstractPFT; subpft, wdom, gdd0, gdd5, tcm, tmin, pftlist, pftstates, gdom)
    # Example overrides then fallback
    if get_characteristic(pft, :c4)
        return Savanna()  # your custom biome type
    else
        return Biome.assign_biome(pft; subpft, wdom, gdd0, gdd5, tcm, tmin, pftlist, pftstates, gdom)
    end
end

setup = ModelSetup(BaseModel();
    tas=tas_r, pr=pr_r, clt=clt_r, ksat=ksat_r, whc=whc_r,
    test=test_r, co2=373.8, pftlist=pfts, biome_assignment=my_biome_assign)

execute(setup; outfile="output_BaseModel.nc")
```

