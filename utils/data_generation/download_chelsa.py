#!/usr/bin/env python3
"""
Download CHELSA V2.1 monthly climatologies and write them as Biome.jl inputs.

    tas -> <outdir>/tas_<period>.nc   monthly mean temperature  (degC)
    pr  -> <outdir>/pr_<period>.nc    monthly total precipitation (mm)
    clt -> <outdir>/clt_<period>.nc   total cloud cover (%)

Files have dims (time=12, lat, lon), lat ascending, cell-centre coordinates,
the raw CHELSA integers with CHELSA's scale_factor/add_offset, _FillValue -9999
and the ocean masked with global_land_mask.

Examples
  python3 utils/data_generation/download_chelsa.py --res 0.5deg --outdir inputs/55km
  python3 utils/data_generation/download_chelsa.py --res 30s --bbox -25 35 60 72 --outdir inputs/1km

Source: https://os.zhdk.cloud.switch.ch/chelsav2/GLOBAL/climatologies/
Requires: numpy, rasterio, netCDF4, requests, global_land_mask.
"""
import argparse
import os

import numpy as np
import rasterio
import requests
from affine import Affine
from netCDF4 import Dataset
from rasterio.enums import Resampling
from rasterio.vrt import WarpedVRT
from rasterio.windows import Window

BASE_URL = "https://os.zhdk.cloud.switch.ch/chelsav2/GLOBAL/climatologies"
FILL = -9999.0
BLOCK_ROWS = 1080
VARS = {
    "tas": ("monthly mean temperature", "degC"),
    "pr": ("monthly total precipitation", "mm"),
    "clt": ("total cloud cover", "percent"),
}
RES = {"0.5deg": 0.5, "30s": 1.0 / 120.0}


def target_grid(res, bbox=None):
    """North-up transform, size and cell centres of a grid snapped to `res`.
    bbox = (W, S, E, N) or None for the globe."""
    w, s, e, n = bbox or (-180.0, -90.0, 180.0, 90.0)
    c0 = int(np.floor((w + 180) / res + 1e-9))
    c1 = int(np.ceil((e + 180) / res - 1e-9))
    r0 = int(np.floor((90 - n) / res + 1e-9))
    r1 = int(np.ceil((90 - s) / res - 1e-9))
    west, north = -180 + c0 * res, 90 - r0 * res
    width, height = c1 - c0, r1 - r0
    lon = west + (np.arange(width) + 0.5) * res
    lat_north_up = north - (np.arange(height) + 0.5) * res
    return Affine(res, 0, west, 0, -res, north), width, height, lon, lat_north_up


def download(url, download_dir):
    """Download `url` into `download_dir` unless it is already there.
    Returns (path, downloaded_now)."""
    os.makedirs(download_dir, exist_ok=True)
    path = os.path.join(download_dir, url.rsplit("/", 1)[-1])
    if os.path.exists(path):
        return path, False
    print(f"  downloading {url}", flush=True)
    with requests.get(url, stream=True, timeout=120) as r:
        r.raise_for_status()
        with open(path + ".part", "wb") as f:
            for chunk in r.iter_content(chunk_size=16 << 20):
                f.write(chunk)
    os.replace(path + ".part", path)
    return path, True


def source_nodata(src):
    # CHELSA tas/pr declare nodata -2147483647 on a UInt16 band, which cannot occur.
    nd, dtype = src.nodata, np.dtype(src.dtypes[0])
    if nd is not None and dtype.kind in "ui":
        info = np.iinfo(dtype)
        if not info.min <= nd <= info.max:
            return None
    return nd


def land_mask(lon, lat):
    from global_land_mask import globe
    lon2, lat2 = np.meshgrid(lon, lat)
    return globe.is_land(lat2, np.where(lon2 >= 180, lon2 - 360, lon2))


def create_nc(path, var, lon, lat, scale, offset):
    ds = Dataset(path, "w", format="NETCDF4")
    ds.createDimension("time", 12)
    ds.createDimension("lat", len(lat))
    ds.createDimension("lon", len(lon))
    for name, vals, units in (("lat", lat, "degrees_north"), ("lon", lon, "degrees_east")):
        v = ds.createVariable(name, "f8", (name,))
        v[:], v.units = vals, units
    t = ds.createVariable("time", "i4", ("time",))
    t[:], t.units = np.arange(1, 13), "month"
    v = ds.createVariable(var, "f4", ("time", "lat", "lon"), fill_value=FILL, zlib=True,
                          complevel=1, chunksizes=(1, min(len(lat), 1080), min(len(lon), 1080)))
    v.long_name, v.units = VARS[var]
    v.scale_factor, v.add_offset = scale, offset
    v.set_auto_maskandscale(False)
    return ds, v


def build(var, args, grid):
    transform, width, height, lon, lat = grid
    out_path = os.path.join(args.outdir, f"{var}_{args.period}.nc")
    if os.path.exists(out_path) and not args.overwrite:
        print(f"{out_path} exists, skipping (use --overwrite)")
        return
    print(f"[{var}] -> {out_path} ({width} x {height})", flush=True)
    ds = None
    try:
        for month in range(1, 13):
            name = f"CHELSA_{var}_{month:02d}_{args.period}_V.2.1.tif"
            src_path, fresh = download(f"{BASE_URL}/{args.period}/{var}/{name}", args.download_dir)
            with rasterio.open(src_path) as src:
                if ds is None:
                    ds, v = create_nc(out_path + ".part", var, lon, lat[::-1],
                                      src.scales[0], src.offsets[0])
                with WarpedVRT(src, crs="EPSG:4326", transform=transform, width=width,
                               height=height, resampling=Resampling[args.resampling],
                               src_nodata=source_nodata(src), nodata=FILL, dtype="float32") as vrt:
                    for r0 in range(0, height, BLOCK_ROWS):
                        r1 = min(height, r0 + BLOCK_ROWS)
                        a = vrt.read(1, window=Window(0, r0, width, r1 - r0))
                        a[~np.isfinite(a)] = FILL
                        if not args.no_land_mask:
                            a[~land_mask(lon, lat[r0:r1])] = FILL
                        v[month - 1, height - r1:height - r0, :] = a[::-1, :]
            if fresh and not args.keep_downloads:
                os.remove(src_path)
            print(f"  month {month:02d} done", flush=True)
        ds.close()
        ds = None
        os.replace(out_path + ".part", out_path)
    finally:
        if ds is not None:
            ds.close()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--res", choices=RES, required=True)
    p.add_argument("--outdir", required=True)
    p.add_argument("--bbox", nargs=4, type=float, metavar=("W", "S", "E", "N"), help="default: global")
    p.add_argument("--vars", nargs="+", choices=VARS, default=list(VARS))
    p.add_argument("--period", default="1981-2010")
    p.add_argument("--resampling", default="nearest", choices=["nearest", "average", "bilinear"])
    p.add_argument("--download-dir", help="default: <outdir>/downloads")
    p.add_argument("--keep-downloads", action="store_true")
    p.add_argument("--no-land-mask", action="store_true")
    p.add_argument("--overwrite", action="store_true")
    args = p.parse_args()
    args.download_dir = args.download_dir or os.path.join(args.outdir, "downloads")
    os.makedirs(args.outdir, exist_ok=True)

    grid = target_grid(RES[args.res], args.bbox)
    with rasterio.Env(GDAL_HTTP_MAX_RETRY=5, GDAL_HTTP_RETRY_DELAY=10, GDAL_CACHEMAX=1024):
        for var in args.vars:
            build(var, args, grid)


if __name__ == "__main__":
    main()
