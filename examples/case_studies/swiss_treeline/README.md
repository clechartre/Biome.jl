# Swiss treeline case study

Regional calibration of the GDD5 lower bound of BorealEvergreen and
BorealDeciduous against the Swiss NFI, BIOME4 runs with and without the
calibrated bounds (9–9.5 °E, 46.5–47 °N, ≈90 m), and evaluation of the modelled
treeline against Copernicus Tree Cover Density.

Run from this folder, which has its own environment (Biome + plotting and
geometry packages):

    cd examples/case_studies/swiss_treeline
    julia --project=. -e 'using Pkg; Pkg.develop(path="../../.."); Pkg.instantiate()'
    julia --project=. 02_run_biome4.jl

Data goes to `data/` in this folder (or `$SWISS_DATA`).

| Step | Script | Output (in `data/`) |
|---|---|---|
| 0 | `00_download_chelsa_ch.jl` | `chelsa_ch_90m/CHELSA_HR_{tas,pr}_highres_1981-2010.nc` (≈3.1 GB download) |
| 1 | `01_calibrate_gdd5.jl evergreen`, `01_calibrate_gdd5.jl deciduous` | `calibration/`: likelihood grid, bootstrap CI and plots per PFT |
| 2 | `02_run_biome4.jl`, `02_run_biome4.jl unparametrized` | `runs/output_{parametrized,unparametrized}.nc` |
| 3 | `03_build_treeline_proxy.jl [tcd_min ...]` | `treeline/treeline_proxy_*.tif` |
| 4 | `04_extract_treeline.jl` | `runs/output_*_treeline.tif` |
| 5 | `05_plot_figure.jl [proxy.tif]` | `figure_5.pdf/.png` |
| 6 | `06_treeline_distance.jl [proxy.tif]` | printed: horizontal distance and vertical difference to the proxy |
| 7 | `07_treeline_height.jl` | printed: treeline elevation statistics |

Step 1 is a cluster job (100 × 100 grid, use many threads). Step 2 uses the
bounds it found (BorealEvergreen 443, BorealDeciduous 873); the unparametrized
run keeps the BIOME4 defaults. The proxy used in the main text is
TCD ≥ 30 % above 1500 m:

    ELEV_MIN=1500 julia --project=. 03_build_treeline_proxy.jl 30

Steps 5 and 6 use that proxy unless another one is given.

## Inputs

| File in `data/` | Source |
|---|---|
| `chelsa_ch_90m/CHELSA_HR_{tas,pr}_highres_1981-2010.nc` | step 0, CHELSA Switzerland (Karger et al. 2017) |
| `chelsa_ch_90m/CHELSA_HR_clt_climatology_1981-2010_formatted.nc` | not public: 90 m cloud cover (fraction × 10) on request from the CHELSA team |
| `whc_90m.nc`, `Ksat_90m.nc` | Made with [makesoil](https://github.com/ARVE-Research/makesoil) on the CHELSA-CH grid |
| `elevation_90m_switzerland.tif` | [swissALTI3D](https://www.swisstopo.admin.ch/en/height-model-swissalti3d), aggregated to the CHELSA-CH grid (calibration, step 1) |
| `elevation_100m.nc` | same DEM on the TCD grid: `cdo remapnn,TCD_2012_100m_remapped.nc elevation_90m.nc elevation_100m.nc` |
| `TCD_2012_100m_remapped.nc` | [Copernicus HRL Tree Cover Density 2012, 100 m](https://land.copernicus.eu/en/products/high-resolution-layer-tree-cover-density) (login required), clipped to the window, then `cdo remapnn,runs/output_parametrized.nc TCD.nc TCD_2012_100m_remapped.nc` |
| `ground_truth/{evergreen,deciduous}_wgs84_90m.nc` (in this folder) | Swiss NFI forest mixture proportion (Fischer & Traub 2019), TODO: threshold, as presence (1) / absence (0) on the CHELSA-CH grid |

Model outputs are stored with Y north → south; steps 5–7 flip the treeline
rasters accordingly. Check: the treeline elevation sd is ≈ 75–100 m when the
orientation is right, ≈ 500 m when mirrored.
