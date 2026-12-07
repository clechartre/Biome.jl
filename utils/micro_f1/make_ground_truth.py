#!/usr/bin/env python3
"""
Download the ground-truth maps of the micro-F1 evaluation (utils/micro_f1/micro_f1.jl)
and resample them onto the model grids:

    --res 0.5deg : global, 720 x 360
    --res 30s    : Europe (lon -25..60, lat 35..72), 10200 x 4440

The grid definition is shared with make_chelsa_climatologies.py, so the ground
truth and the CHELSA inputs (hence the model output) are cell-for-cell
identical and need no further `cdo remapnn`.

Datasets
  glcnmo  : GLCNMO version 3 (2013) land cover, 15", 20 classes
            https://github.com/globalmaps/gm_lc_v3 (4 zipped GeoTIFF tiles)
            -> glcnmo_<res>.nc, Band1 = GLCNMO class 1..20
  resolve : RESOLVE Ecoregions 2017 (Dinerstein et al. 2017), polygons
            https://storage.googleapis.com/teow2016/Ecoregions2017.zip
            -> resolve_<res>.nc, Band1 = BIOME_NUM 1..14
            (the "Rock and Ice" polygons carry BIOME_NUM 11 in the source
            data and are kept as such)

Output: NetCDF4, int16 `Band1(lat, lon)`, _FillValue -9999, lat ascending,
lat/lon = cell centres. These are the files micro_f1.jl reads as the
`glcnmo` / `resolve` entries of FILES (variable "Band1").

Resampling: categorical, so `mode` (majority class of the source cells in each
target cell) by default; `--resampling nearest` gives the cdo-remapnn-like
behaviour used for the previous ground-truth files. RESOLVE is first
rasterized (cell-centre rule) on a grid `--oversample` times finer than the
target (default: 30" for 0.5deg, 15" for 30s) and then resampled.

Examples
  python3 utils/micro_f1/make_ground_truth.py --res 0.5deg   # -> utils/micro_f1/data/ground_truth/55km
  python3 utils/micro_f1/make_ground_truth.py --res 30s      # -> utils/micro_f1/data/ground_truth/1km

Requires: GDAL command-line tools (gdal_rasterize), numpy, rasterio, netCDF4,
requests.
"""
import argparse
import datetime
import os
import subprocess
import sys

import numpy as np
import rasterio
from netCDF4 import Dataset
from rasterio.enums import Resampling
from rasterio.vrt import WarpedVRT
from rasterio.windows import Window

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_chelsa_climatologies import EUROPE, RES, download, region, target_grid  # noqa: E402

FILL = -9999

GLCNMO_URL = "https://raw.githubusercontent.com/globalmaps/gm_lc_v3/master"
GLCNMO_TILES = ["gm_lc_v3_1_1", "gm_lc_v3_1_2", "gm_lc_v3_2_1", "gm_lc_v3_2_2"]
GLCNMO_CLASSES = range(1, 21)

RESOLVE_URL = "https://storage.googleapis.com/teow2016/Ecoregions2017.zip"
RESOLVE_LAYER = "Ecoregions2017"
RESOLVE_CLASSES = range(1, 15)

DEFAULT_OVERSAMPLE = {"0.5deg": 60, "30s": 2}


# -----------------------------------------------------------------------------
# Resample a categorical raster onto the target grid and write NetCDF
# -----------------------------------------------------------------------------
def warp_to_nc(src_path, grid, out_path, resampling, classes, src_nodata, attrs,
               block_rows=1080, warp_mem=2048):
    transform, width, height, lon, lat_nu = grid
    valid = np.zeros(256, dtype=bool)
    valid[list(classes)] = True

    tmp = out_path + ".part"
    ds = Dataset(tmp, "w", format="NETCDF4")
    try:
        ds.createDimension("lat", height)
        ds.createDimension("lon", width)
        for name, vals, ln, un in (("lat", lat_nu[::-1], "latitude", "degrees_north"),
                                   ("lon", lon, "longitude", "degrees_east")):
            v = ds.createVariable(name, "f8", (name,))
            v[:] = vals
            v.long_name, v.units = ln, un
        band = ds.createVariable("Band1", "i2", ("lat", "lon"), fill_value=FILL, zlib=True,
                                 complevel=4, shuffle=True,
                                 chunksizes=(min(height, 1080), min(width, 1080)))
        band.set_auto_maskandscale(False)
        for k, val in attrs.items():
            setattr(ds if k != "long_name" else band, k, val)
        ds.resampling = resampling
        ds.history = (f"{datetime.datetime.now().isoformat(timespec='seconds')}: "
                      + " ".join([os.path.basename(sys.argv[0])] + sys.argv[1:]))

        with rasterio.open(src_path) as src, \
             WarpedVRT(src, crs="EPSG:4326", transform=transform, width=width, height=height,
                       resampling=Resampling[resampling], src_nodata=src_nodata, nodata=0,
                       warp_mem_limit=warp_mem) as vrt:
            for r0 in range(0, height, block_rows):
                r1 = min(height, r0 + block_rows)
                a = vrt.read(1, window=Window(0, r0, width, r1 - r0))
                out = np.where(valid[a], a, FILL).astype(np.int16)
                band[height - r1:height - r0, :] = out[::-1, :]   # north-up -> lat ascending
        ds.close()
        ds = None
        os.replace(tmp, out_path)
    finally:
        if ds is not None:
            ds.close()


# -----------------------------------------------------------------------------
# GLCNMO
# -----------------------------------------------------------------------------
def build_glcnmo(args, grid, out_path):
    tiles = []
    for t in GLCNMO_TILES:
        path, _ = download(f"{GLCNMO_URL}/{t}.zip", args.download_dir)
        tiles.append(f"/vsizip/{os.path.abspath(path)}/{t}.tif")

    # Mosaic the 4 tiles (90° x 180° each); 0 is not a GLCNMO class -> nodata.
    vrt = os.path.join(args.download_dir, "gm_lc_v3.vrt")
    run(["gdalbuildvrt", "-overwrite", "-srcnodata", "0", "-vrtnodata", "0", vrt] + tiles)

    warp_to_nc(vrt, grid, out_path, args.resampling, GLCNMO_CLASSES, src_nodata=0, attrs={
        "long_name": "GLCNMO v3 land cover class (1-20)",
        "title": "GLCNMO version 3 (2013) on the micro-F1 grid",
        "source": GLCNMO_URL,
        "credit": "Global Land Cover by National Mapping Organizations: GLCNMO Version 3 "
                  "(c) Geospatial Information Authority of Japan, Chiba University and "
                  "Collaborating Organizations",
    })


# -----------------------------------------------------------------------------
# RESOLVE
# -----------------------------------------------------------------------------
def build_resolve(args, grid, out_path):
    zip_path, _ = download(RESOLVE_URL, args.download_dir)
    shp = f"/vsizip/{os.path.abspath(zip_path)}/{RESOLVE_LAYER}.shp"

    transform, width, height = grid[:3]
    w, n = transform.c, transform.f
    e, s = w + width * transform.a, n + height * transform.e
    fine = transform.a / args.oversample
    tag = f"{args.res}_{'global' if width * transform.a >= 360 else f'{w:g}_{s:g}_{e:g}_{n:g}'}"
    fine_tif = os.path.join(args.download_dir, f"resolve_biome_num_{tag}_x{args.oversample}.tif")

    if args.overwrite or not os.path.exists(fine_tif):
        print(f"  rasterizing RESOLVE BIOME_NUM at {fine * 3600:g}\"", flush=True)
        run(["gdal_rasterize", "-l", RESOLVE_LAYER, "-a", "BIOME_NUM",
             "-ot", "Byte", "-init", "0", "-a_nodata", "0",
             "-te", str(w), str(s), str(e), str(n), "-tr", str(fine), str(fine),
             "-co", "COMPRESS=DEFLATE", "-co", "TILED=YES", "-co", "BIGTIFF=IF_SAFER",
             shp, fine_tif])

    warp_to_nc(fine_tif, grid, out_path, args.resampling, RESOLVE_CLASSES, src_nodata=0, attrs={
        "long_name": "RESOLVE Ecoregions 2017 BIOME_NUM (1-14)",
        "title": "RESOLVE Ecoregions 2017 biomes on the micro-F1 grid",
        "source": RESOLVE_URL,
        "reference": "Dinerstein et al. (2017), BioScience 67(6), 534-545, "
                     "doi:10.1093/biosci/bix014",
        "oversample": f"rasterized at 1/{args.oversample} of the target cell size",
    })


# -----------------------------------------------------------------------------
def run(cmd):
    print("  $ " + " ".join(cmd), flush=True)
    subprocess.run(cmd, check=True)


# Data root: utils/micro_f1/data/ shared with the Julia scripts (override with MICROF1_DATA).
DATA = os.environ.get("MICROF1_DATA",
                      os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
SCALE_DIR = {"0.5deg": "55km", "30s": "1km"}

def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--res", choices=RES, required=True,
                   help="0.5deg (global by default) or 30s (Europe by default)")
    p.add_argument("--outdir", default=None,
                   help="default: utils/micro_f1/data/ground_truth/<55km|1km> ")
    p.add_argument("--datasets", nargs="+", choices=["glcnmo", "resolve"], default=["glcnmo", "resolve"])
    p.add_argument("--download-dir", default=None,
                   help="where the source files are downloaded/kept (default: utils/micro_f1/data/downloads/ground_truth)")
    p.add_argument("--bbox", nargs=4, type=float, metavar=("W", "S", "E", "N"),
                   help=f"lon/lat box (default: global at 0.5deg, Europe {EUROPE} at 30s)")
    p.add_argument("--global", dest="global_", action="store_true", help="whole globe (also at 30s)")
    p.add_argument("--resampling", default="mode", choices=["mode", "nearest"])
    p.add_argument("--oversample", type=int, default=None,
                   help="RESOLVE rasterization: fine cells per target cell side "
                        "(default 60 for 0.5deg, 2 for 30s)")
    p.add_argument("--overwrite", action="store_true")
    args = p.parse_args()

    args.outdir = args.outdir or os.path.join(DATA, "ground_truth", SCALE_DIR[args.res])
    args.download_dir = args.download_dir or os.path.join(DATA, "downloads", "ground_truth")
    args.oversample = args.oversample or DEFAULT_OVERSAMPLE[args.res]
    os.makedirs(args.outdir, exist_ok=True)
    os.makedirs(args.download_dir, exist_ok=True)
    grid = target_grid(RES[args.res], region(args))
    print(f"target grid {args.res}: {grid[1]} x {grid[2]}, "
          f"lon {grid[3][0]:.5f}..{grid[3][-1]:.5f}, lat {grid[4][-1]:.5f}..{grid[4][0]:.5f}")

    builders = {"glcnmo": build_glcnmo, "resolve": build_resolve}
    with rasterio.Env(GDAL_CACHEMAX=1024):
        for name in args.datasets:
            out_path = os.path.join(args.outdir, f"{name}_{args.res}.nc")
            if os.path.exists(out_path) and not args.overwrite:
                print(f"{out_path} exists, skipping (use --overwrite)")
                continue
            print(f"[{name}] -> {out_path} (resampling={args.resampling})", flush=True)
            builders[name](args, grid, out_path)


if __name__ == "__main__":
    main()
