#!/usr/bin/env python3
"""
Download the micro-F1 ground truths and resample them onto the CHELSA grid
written by utils/data_generation/download_chelsa.py (same --res and --bbox give
cell-for-cell identical grids).

  glcnmo  : GLCNMO v3 (2013) land cover, classes 1-20
            https://github.com/globalmaps/gm_lc_v3
  resolve : RESOLVE Ecoregions 2017, BIOME_NUM 1-14 (Dinerstein et al. 2017)
            https://storage.googleapis.com/teow2016/Ecoregions2017.zip

Output: <outdir>/<name>_<res>.nc, int16 Band1(lat, lon), _FillValue -9999.
Categorical resampling uses the majority class (mode). RESOLVE polygons are
first rasterized on a grid --oversample times finer than the target.

Examples
  python3 utils/micro_f1/make_ground_truth.py --res 0.5deg --outdir data/ground_truth/55km
  python3 utils/micro_f1/make_ground_truth.py --res 30s --bbox -25 35 60 72 --outdir data/ground_truth/1km

Requires: GDAL command-line tools, numpy, rasterio, netCDF4, requests.
"""
import argparse
import os
import subprocess
import sys

import numpy as np
import rasterio
from netCDF4 import Dataset
from rasterio.enums import Resampling
from rasterio.vrt import WarpedVRT
from rasterio.windows import Window

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data_generation"))
from download_chelsa import RES, download, target_grid  # noqa: E402

FILL = -9999
BLOCK_ROWS = 1080
GLCNMO_URL = "https://raw.githubusercontent.com/globalmaps/gm_lc_v3/master"
GLCNMO_TILES = ["gm_lc_v3_1_1", "gm_lc_v3_1_2", "gm_lc_v3_2_1", "gm_lc_v3_2_2"]
RESOLVE_URL = "https://storage.googleapis.com/teow2016/Ecoregions2017.zip"
DEFAULT_OVERSAMPLE = {"0.5deg": 60, "30s": 2}


def run(cmd):
    print("  $ " + " ".join(cmd), flush=True)
    subprocess.run(cmd, check=True)


def warp_to_nc(src_path, grid, out_path, classes, long_name):
    transform, width, height, lon, lat = grid
    valid = np.zeros(256, dtype=bool)
    valid[list(classes)] = True
    ds = Dataset(out_path + ".part", "w", format="NETCDF4")
    try:
        ds.createDimension("lat", height)
        ds.createDimension("lon", width)
        for name, vals, units in (("lat", lat[::-1], "degrees_north"), ("lon", lon, "degrees_east")):
            v = ds.createVariable(name, "f8", (name,))
            v[:], v.units = vals, units
        band = ds.createVariable("Band1", "i2", ("lat", "lon"), fill_value=FILL, zlib=True,
                                 chunksizes=(min(height, 1080), min(width, 1080)))
        band.long_name = long_name
        band.set_auto_maskandscale(False)
        with rasterio.open(src_path) as src, \
             WarpedVRT(src, crs="EPSG:4326", transform=transform, width=width, height=height,
                       resampling=Resampling.mode, src_nodata=0, nodata=0) as vrt:
            for r0 in range(0, height, BLOCK_ROWS):
                r1 = min(height, r0 + BLOCK_ROWS)
                a = vrt.read(1, window=Window(0, r0, width, r1 - r0))
                band[height - r1:height - r0, :] = np.where(valid[a], a, FILL).astype(np.int16)[::-1, :]
        ds.close()
        ds = None
        os.replace(out_path + ".part", out_path)
    finally:
        if ds is not None:
            ds.close()


def build_glcnmo(args, grid, out_path):
    tiles = []
    for t in GLCNMO_TILES:
        path, _ = download(f"{GLCNMO_URL}/{t}.zip", args.download_dir)
        tiles.append(f"/vsizip/{os.path.abspath(path)}/{t}.tif")
    vrt = os.path.join(args.download_dir, "gm_lc_v3.vrt")
    run(["gdalbuildvrt", "-overwrite", "-srcnodata", "0", "-vrtnodata", "0", vrt] + tiles)
    warp_to_nc(vrt, grid, out_path, range(1, 21), "GLCNMO v3 land cover class")


def build_resolve(args, grid, out_path):
    zip_path, _ = download(RESOLVE_URL, args.download_dir)
    transform, width, height = grid[:3]
    w, n = transform.c, transform.f
    e, s = w + width * transform.a, n + height * transform.e
    fine = transform.a / args.oversample
    fine_tif = os.path.join(args.download_dir, f"resolve_{args.res}_{w:g}_{s:g}_{e:g}_{n:g}_x{args.oversample}.tif")
    if args.overwrite or not os.path.exists(fine_tif):
        run(["gdal_rasterize", "-l", "Ecoregions2017", "-a", "BIOME_NUM", "-ot", "Byte",
             "-init", "0", "-a_nodata", "0", "-te", str(w), str(s), str(e), str(n),
             "-tr", str(fine), str(fine), "-co", "COMPRESS=DEFLATE", "-co", "TILED=YES",
             "-co", "BIGTIFF=IF_SAFER", f"/vsizip/{os.path.abspath(zip_path)}/Ecoregions2017.shp", fine_tif])
    warp_to_nc(fine_tif, grid, out_path, range(1, 15), "RESOLVE Ecoregions 2017 BIOME_NUM")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--res", choices=RES, required=True)
    p.add_argument("--outdir", required=True)
    p.add_argument("--bbox", nargs=4, type=float, metavar=("W", "S", "E", "N"), help="default: global")
    p.add_argument("--datasets", nargs="+", choices=["glcnmo", "resolve"], default=["glcnmo", "resolve"])
    p.add_argument("--download-dir", help="default: <outdir>/downloads")
    p.add_argument("--oversample", type=int, help="RESOLVE: fine cells per target cell (default 60 at 0.5deg, 2 at 30s)")
    p.add_argument("--overwrite", action="store_true")
    args = p.parse_args()
    args.download_dir = args.download_dir or os.path.join(args.outdir, "downloads")
    args.oversample = args.oversample or DEFAULT_OVERSAMPLE[args.res]
    os.makedirs(args.outdir, exist_ok=True)

    grid = target_grid(RES[args.res], args.bbox)
    builders = {"glcnmo": build_glcnmo, "resolve": build_resolve}
    with rasterio.Env(GDAL_CACHEMAX=1024):
        for name in args.datasets:
            out_path = os.path.join(args.outdir, f"{name}_{args.res}.nc")
            if os.path.exists(out_path) and not args.overwrite:
                print(f"{out_path} exists, skipping (use --overwrite)")
                continue
            print(f"[{name}] -> {out_path}", flush=True)
            builders[name](args, grid, out_path)


if __name__ == "__main__":
    main()
