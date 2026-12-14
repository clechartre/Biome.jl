# BIOME4

![BIOME4 example](assets/output_b4.svg)

**Figure.** Example BIOME4-family output. The NetCDF typically contains `biome` (class id), `optpft` (dominant PFT id), and `npp` (per-PFT) on the model grid.

We offer two ways to run the BIOME4 logic:

---

## 1) Original BIOME4

This path follows an exact translation of the original BIOME core (Haxeltine & Prentice; Kaplan & Prentice). The original Fortran sources by Jed O. Kaplan are available at: https://github.com/jedokaplan/BIOME4

### Inputs (climatologies; aligned grids)

- **Temperature (`pr`)**: °C, monthly means (stacked in the 3rd dimension)  
- **Precipitation (`pr`)**: mm month⁻¹, monthly sums/means (consistent with your decision tree)  
- **Sun/Cloud (`sun` or `clt`)**: % (sunshine or cloudiness surrogate)  
- **Soils (`Ksat`, `whc`)**: saturated conductivity (mm h⁻¹) and water-holding capacity (mm cm⁻¹)  
- **CO₂**: a single ppm value representative of the climatology period  
- **PFT list**: default BIOME4 PFTs, or a customized list

### Outputs

- `biome (lon,lat)`: BIOME4 biome id (Kaplan & Prentice mapping)  
- `optpft (lon,lat)`: id of dominant PFT  
- `npp (lon,lat,pft)`: annual NPP per PFT (same order as `pftlist`)

**Notes**
- Ensure all rasters share the same grid/extent and monthly stacking.  
- Units: pr = °C; pr = mm month⁻¹; sun/clt = %; Ksat = mm h⁻¹; WHC = mm cm⁻¹.  
- CO₂ should match the climatology-period mean.

---

## 2) Dominance-mode (modified competition)

This mode keeps the BIOME4 physiology (environmental sieve → LAI & NPP per PFT) but **modifies the competition** step to rank PFTs by **climate-space dominance** plus productivity.

### Rationale (dominance envelope)

We define a fundamental niche for each PFT ($p$) as a set of admissible intervals $[l_{p,j}, u_{p,j}]$ for key environmental predictors $j$, such as absolute minimum temperature ($t_{min}$), growing degree days ($gdd5, gdd0$), mean warm-month temperature ($t_{wm}$), and maximum snow depth ($maxdepth$).

Bounds may be open ($l_{p,j}=-\infty$ and/or $u_{p,j}=+\infty$). All bounds act as hard presence/absence constraints. The finite bounds of the PFT's niche predictors (see below) also shape the suitability, as a **soft edge inside the interval**: suitability is 1 in the core of the niche and declines only within a zone of width

```math
w_{p,j} = \min\left(0.2\,R_{p,j},\ \tfrac{u_{p,j} - l_{p,j}}{2}\right), \qquad s_{p,j} = w_{p,j}/2
```

next to each finite bound, where $R_{p,j}$ is the PFT's own range of the predictor: from the bound to the 1 or 99 % quantile of the predictor over the grid cells inside all of the PFT's constraints, or $u_{p,j} - l_{p,j}$ when both bounds are finite (the cap only applies to two-sided intervals). The fraction 0.2 is `Biome.NICHE_MARGIN`. These own ranges are computed by the driver from the input climate of the run, so they change with it (e.g. in palaeo or future runs). The distance to the core of the niche is

```math
d_{p,j}(x_j) = \max\left(l_{p,j} + w_{p,j} - x_j,\ x_j - (u_{p,j} - w_{p,j}),\ 0\right)
```

with the term of an open bound omitted. The same rule applies to one- and two-sided intervals; for narrow intervals the two zones meet and the kernel reduces to a Gaussian centred on the interval. A one-sided bound evaluated outside a run (no grid available) uses the predictor's natural range (`Biome.NATURAL_LIMITS`, 0.5–99.5 % quantiles over land, 1981–2010) as the far end of $R_{p,j}$.

#### Which predictors define the suitability

The default candidates (`Biome.DEFAULT_NICHE_PREDICTORS`) are, in order of priority, $t_{cm}$, $t_{wm}$, $gdd5$ and $t_{min}$ for trees, with $gdd0$ in place of $gdd5$ for PFTs with `grass = true`. A candidate counts for a PFT only if the PFT has a finite bound on it. After the covariation screening (below), each PFT keeps at most three predictors (`Biome.DEFAULT_MAX_NICHE_PREDICTORS`), the first in this order. Set `max_niche_predictors` in `ModelSetup` to keep more (e.g. `4`), or to `nothing` to keep every screened predictor. A PFT without a finite $t_{cm}$ or $gdd$ bound therefore gives the place to $t_{min}$: the tropical PFTs, bounded on $t_{wm}$ and $t_{min}$, decline towards the frost line. Other constraints, such as $maxdepth$ or `swb`, still decide whether the PFT is present, but they do not shape its suitability; `swb` cannot be a niche predictor.

Use `set_niche_predictors!` to choose other predictors or add your own. Every predictor needs a natural range: built-in variables already have one, and a custom predictor must be registered first (see below).

```julia
set_natural_range!(:sand, sand_raster)
set_niche_predictors!(add = (:sand,))                # default candidates + sand (last in priority)
set_niche_predictors!(trees = (:tmin, :twm, :gdd5))  # replace the tree set
reset_niche_predictors!()                            # back to the defaults
```

You can also override the sets for one run only, with `execute(setup; niche_predictors = (trees = (...), grasses = (...)))`, or with a single tuple that applies to every PFT. The order of a set is its priority.

#### Natural range of additional predictors

Pass either the predictor's raster, from which the 0.5 and 99.5 % quantiles are computed (missing, non-finite and `-9999` cells are ignored), or a `(lower, upper)` tuple:

```julia
setup = ModelSetup(BIOMEDominanceModel();
                   tas=tas, pr=pr, clt=clt, ksat=ksat, whc=whc,
                   sand=sand_raster,                       # additional predictor
                   pftlist=pfts,
                   natural_ranges=(; sand=sand_raster))    # or (; sand=(0.0, 100.0))
```

`natural_range(raster)` returns the quantiles without registering them, so you can inspect them first. Registering a range does not add the predictor to the suitability: call `set_niche_predictors!(add = (:sand,))` after `ModelSetup`. Predictors used only to exclude a PFT, such as binary masks, need no natural range.

For a grid cell with environmental vector $\mathbf{x}$, the squared standardized distance to the core of the niche is:

```math
\Delta_p^2(\mathbf{x}) = \sum_{j \in J_p} \left( \frac{d_{p,j}(x_j)}{s_{p,j}} \right)^2
```

An environmental suitability index $S_p(\mathbf{x})$ is derived using a Gaussian kernel, bounded below at 0.01:

```math
S_p(\mathbf{x}) = \max\left( \exp \left( -\tfrac{1}{2} \Delta_p^2(\mathbf{x}) \right),\ 0.01 \right)
```

$S_p = 1$ in the optimal part of the niche for every PFT. Towards a bound it declines to $S_p = \exp(-2) \approx 0.14$ at the bound itself. The dominance class does not enter the suitability.

The competitive score combines this fitness with the PFT's potential Net Primary Production (NPP), divided by its dominance class $D_p$ (1 = most dominant; values follow Prentice et al., 1992):

```math
C_p(\mathbf{x}) = \frac{\text{NPP}_p(\mathbf{x}) \cdot S_p(\mathbf{x})}{D_p}
```

$D_p$ only sets the competitive weight. Only PFTs without any finite bound have $S_p = 1$ everywhere.

When running `BIOMEDominanceModel` or `BaseModel`, the driver screens the candidate niche
predictors separately for each PFT before calculating this score, and removes
covarying ones. It uses the grid cells inside that PFT's constraints and
applies a stepwise variance inflation factor (VIF) filter: while some
predictors have a VIF above `vif_threshold` (default 10, an `execute`
keyword) and can be dropped (next paragraph), the one of them that comes last
in the priority order is dropped, and the VIFs are recomputed. Of $t_{cm}$ and
$t_{min}$, for instance, $t_{cm}$ stays. The first `max_niche_predictors` (a `ModelSetup` keyword, default 3, `nothing`
for no cap) of the remaining ones are kept. `BIOME4Model` uses Kaplan's
rule-based competition and no suitability.

A predictor is dropped only if its bounds are redundant. Each of its finite
bounds must be covered by a remaining predictor that covaries with it
($|r| \geq 0.7$) and is bounded on the same side of their shared axis (the
opposite side when $r < 0$). Two covarying predictors that limit the niche at
opposite ends, such as $gdd5$ with a cold bound and $t_{min}$ with a warm
bound, are therefore both kept, so the suitability declines at both edges.


All PFTs present in the grid cell are ranked by this competitive score $C_p$, and the highest-scoring PFT is selected as the dominant type (**optpft**). Sub-dominant woody and grass types are also recorded to capture mixed ecosystem states.

### Outputs

Same schema as the original mode (`biome`, `optpft`, `npp`).  
The **biome** is still assigned using the BIOME4 PFT→biome mapping after dominance is chosen.

---

## What’s different in competition?

At a high level, both modes:

1. **Sieve PFTs** by physiological constraints (e.g., `tmin`, `gdd5/gdd0`, `tcm`, `twm`, `snow max depth`, `site water balance`).  
2. Compute **LAI** and **NPP** for all surviving PFTs.

They diverge at step (3):

| Step | Original BIOME4 | Dominance-mode (Biome.jl) |
|---|---|---|
| 3. Competition | Rule-based comparisons of woody vs. grass PFTs using thresholds on LAI, NPP, fire/greendays, and hand-crafted switches (e.g., temperate evergreen vs. cool conifer; woody-desert fallback; tundra shrub vs. cold herb). | Continuous **scored ranking**: suitability (1 in the core of the niche, Gaussian decline near the bounds of the PFT's niche predictors: candidates `tcm/twm/gdd5 or gdd0/tmin` by default, VIF-screened, at most `max_niche_predictors`, default 3) × NPP / `dominance_factor`. Highest score wins; subdominants retained for mixed states. |

This preserves BIOME4’s physiology and the environmental sieve, while replacing the final “if/else” winner logic with a continuous dominance score—making it easier to extend to custom PFT sets without rewriting many rule branches.

---

## Output variables (NetCDF)

- Coordinates: `lon`, `lat`  
- **Mechanistic schema**  
  - `biome :: Int16` — BIOME4 biome id  
  - `optpft :: Int16` — dominant PFT id  
  - `npp :: Float64` — shape `(lon, lat, pft)`; includes `num_pfts + 1` slots (default/mixed)
- **Mechanistic scheme: tuning**
  - If you put the model in pft_parametrization mode with `execute(...: pft_parametrization = true)`then the model will skip most ocmputation and return PFT presence right after computing the PFTs climatic enveloppe. Therefore there, the output is `pft_present :: Vector{Int16}`. This will be a binary vector of 1 or 0 representing presence absence.

---

## Minimal troubleshooting

- **Flat/missing output**: check raster alignment/units; inspect the min/max debug prints in the driver.  
- **Everything “NA”**: verify units and that monthly stacks are on the 3rd dimension.  
- **Resume issues**: the driver skips rows where the primary variable (`biome`) already holds non-fill values; remove/rename the outfile to force a clean run.

---

## References

- Haxeltine, A., & Prentice, I. C. (1996). *BIOME3: An equilibrium terrestrial biosphere model based on ecophysiological constraints, resource availability, and competition among plant functional types* Global Biogeochemical Cycles, 10(4), 693–709.
- Kaplan, J. O. (2001). *Geophysical Applications of Vegetation Modeling*.* (Ph.D. thesis), Lund University, Lund, Sweden. doi:10.5281/zenodo.1492908
- Prentice, I. C., Cramer, W., Harrison, S. P., Leemans, R., Monserud, R. A., & Solomon, A. M. (1992). *A Global Biome Model Based on Plant Physiology and Dominance, Soil Properties and Climate.* Journal of Biogeography, 19(2), 117–134.  
- BIOME4 Fortran sources: https://github.com/jedokaplan/BIOME4
