# micro-F1 evaluation (Table 2)

BIOME4 and BIOMEDominance against GLCNMO land cover and RESOLVE ecoregions,
at 0.5° global (55km) and 30" Europe (1km). All data goes to
`utils/micro_f1/data/` (or `$MICROF1_DATA`). Run from the repository root.

1. Climate (CHELSA V2.1, 1981–2010)

       python3 utils/data_generation/download_chelsa.py --res 0.5deg --outdir utils/micro_f1/data/climatologies/55km
       python3 utils/data_generation/download_chelsa.py --res 30s --bbox -25 35 60 72 --outdir utils/micro_f1/data/climatologies/1km

2. Soils: `soils_55km.nc` and `soils_1km.nc` (variables `Ksat`, `whc`) made with
   [makesoil](https://github.com/ARVE-Research/makesoil) on the same grids, placed
   next to the climate files.

3. Ground truth (GLCNMO v3, RESOLVE 2017)

       python3 utils/micro_f1/make_ground_truth.py --res 0.5deg --outdir utils/micro_f1/data/ground_truth/55km
       python3 utils/micro_f1/make_ground_truth.py --res 30s --bbox -25 35 60 72 --outdir utils/micro_f1/data/ground_truth/1km

4. Models

       for m in biome4 dominance; do for s in 55km 1km; do
           julia --project=. --threads=auto utils/micro_f1/run_models_for_microf1.jl $m $s
       done; done

5. Scores → `data/results/micro_f1_master_table.csv` (plus per-class detail and confusion matrices)

       julia --project=. utils/micro_f1/micro_f1.jl

6. Figure (optional) → `data/results/`

       julia --project=. utils/micro_f1/micro_f1_plotting_RESOLVE_and_GLCNMO.jl

Python: `numpy rasterio netCDF4 requests global_land_mask` and the GDAL
command-line tools. Julia: `Biome Rasters ArchGDAL NCDatasets` (+ `CairoMakie
Colors` for the figure).
