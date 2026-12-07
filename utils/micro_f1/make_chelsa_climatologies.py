#!/usr/bin/env python3
"""
Build the CHELSA V2.1 monthly climatologies used as Biome.jl input for the
micro-F1 evaluation (utils/micro_f1/run_models_for_microf1.jl):

    --res 0.5deg : global, 720 x 360
    --res 30s    : Europe (lon -25..60, lat 35..72), 10200 x 4440
                   (same extent as the 1 km RESOLVE / GLCNMO ground truth,
                   see utils/micro_f1/make_ground_truth.py)

    tas -> temp_<period>.nc   variable `temp`  monthly mean temperature  (degC)
    pr  -> prec_<period>.nc   variable `prec`  monthly total precip.     (mm)
    clt -> sun_<period>.nc    variable `sun`   total cloud cover         (%)

(`sun` holds % CLOUD COVER, not sunshine; run_models_for_microf1.jl converts
it with sunshine = 100 - clt.)

Output layout (same as the existing climatologies the models were run on):
  dims (time=12, lat, lon), lat ascending, lon -180..180, float32 holding the
  raw CHELSA integers, with CHELSA's own scale_factor / add_offset
  (tas 0.1 / -273.15, pr 0.1 / 0, clt 0.01 / 0), _FillValue -9999, ocean
  masked with `global_land_mask`.
  lat/lon are the true cell centres of the target grid (e.g. 35.00417 ..
  71.99583 at 30"); the grid definition is shared with make_ground_truth.py.

Source: https://os.zhdk.cloud.switch.ch/chelsav2/GLOBAL/climatologies/<period>/
  tas, pr : native 30", 84°N..90°S (cells north of 84°N are nodata)
  clt     : native 1.5' (0.025°) -> resampled to the target grid

Resampling (--resampling, default `nearest` as in
utils/data_generation/generate_input.py; at 30" tas/pr are then copied
unchanged from the CHELSA grid). `average` is the proper aggregation to 0.5°;
`bilinear` smooths the 1.5' clt at 30".

Examples
  # global 0.5° (~4.8 GB of downloads)
  python3 utils/micro_f1/make_chelsa_climatologies.py --res 0.5deg   # -> utils/micro_f1/data/climatologies/55km

  # 30" Europe; keep the downloaded GeoTIFFs
  python3 utils/micro_f1/make_chelsa_climatologies.py --res 30s --keep-downloads

  # other box / whole globe at 30"
  ... --res 30s --bbox W S E N      |   ... --res 30s --global

Requires: numpy, rasterio, netCDF4, requests, global_land_mask.
"""
import argparse
import datetime
import os
import sys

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

# CHELSA name -> (output variable / file stem, long_name, units)
VARS = {
    "tas": ("temp", "monthly mean temperature", "degC"),
    "pr":  ("prec", "monthly total precipitation", "mm"),
    "clt": ("sun",  "total cloud cover", "percent"),
}
RES = {"0.5deg": 0.5, "30s": 1.0 / 120.0}
EUROPE = (-25.0, 35.0, 60.0, 72.0)                 # W S E N
DEFAULT_BBOX = {"0.5deg": None, "30s": EUROPE}     # None = global


def region(args):
    """Bounding box from --res / --bbox / --global (None = global)."""
    if args.global_:
        return None
    return tuple(args.bbox) if args.bbox else DEFAULT_BBOX[args.res]


# -----------------------------------------------------------------------------
# Target grid
# -----------------------------------------------------------------------------
def target_grid(res, bbox):
    """North-up transform + size of the target grid, snapped to multiples of
    `res` (the global grid is -180..180 x -90..90)."""
    n_lon, n_lat = round(360 / res), round(180 / res)
    if bbox is None:
        c0, c1, r0, r1 = 0, n_lon, 0, n_lat
    else:
        w, s, e, n = bbox
        if not (-180 <= w < e <= 180 and -90 <= s < n <= 90):
            sys.exit(f"invalid --bbox {bbox}")
        c0 = int(np.floor((w + 180) / res + 1e-9))
        c1 = int(np.ceil((e + 180) / res - 1e-9))
        r0 = int(np.floor((90 - n) / res + 1e-9))  # row 0 = north
        r1 = int(np.ceil((90 - s) / res - 1e-9))
    west, north = -180 + c0 * res, 90 - r0 * res
    width, height = c1 - c0, r1 - r0
    transform = Affine(res, 0, west, 0, -res, north)
    lon = west + (np.arange(width) + 0.5) * res
    lat_north_up = north - (np.arange(height) + 0.5) * res
    return transform, width, height, lon, lat_north_up


# -----------------------------------------------------------------------------
# Source files
# -----------------------------------------------------------------------------
def chelsa_name(var, month, period):
    return f"CHELSA_{var}_{month:02d}_{period}_V.2.1.tif"


def download(url, download_dir):
    """Download `url` into `download_dir` (skipped if the file is already
    there). Returns (path, downloaded_now)."""
    os.makedirs(download_dir, exist_ok=True)
    path = os.path.join(download_dir, url.rsplit("/", 1)[-1])
    if os.path.exists(path):
        return path, False
    print(f"  downloading {url}", flush=True)
    tmp = path + ".part"
    with requests.get(url, stream=True, timeout=120) as r:
        r.raise_for_status()
        with open(tmp, "wb") as f:
            for chunk in r.iter_content(chunk_size=16 << 20):
                f.write(chunk)
    os.replace(tmp, path)
    return path, True


def fetch(var, month, period, download_dir):
    """Local path of the CHELSA GeoTIFF (downloaded if needed), or a
    /vsicurl/ path when no download dir is given."""
    url = f"{BASE_URL}/{period}/{var}/{chelsa_name(var, month, period)}"
    if download_dir is None:
        return f"/vsicurl/{url}", False
    return download(url, download_dir)


def source_nodata(src):
    """CHELSA tas/pr declare nodata -2147483647 on a UInt16 band (cannot
    occur); treat only representable values as nodata."""
    nd = src.nodata
    if nd is None:
        return None
    info = np.iinfo(src.dtypes[0]) if np.dtype(src.dtypes[0]).kind in "ui" else None
    if info is not None and not (info.min <= nd <= info.max):
        return None
    return nd


# -----------------------------------------------------------------------------
# Land mask (global_land_mask, evaluated at cell centres), cached per block
# -----------------------------------------------------------------------------
class LandMask:
    def __init__(self, lon, lat_north_up, enabled):
        self.lon, self.lat, self.enabled, self.cache = lon, lat_north_up, enabled, {}
        if enabled:
            from global_land_mask import globe  # noqa: F401  (fail early)
            self.globe = globe

    def block(self, r0, r1):
        if not self.enabled:
            return None
        key = (r0, r1)
        if key not in self.cache:
            lon2, lat2 = np.meshgrid(self.lon, self.lat[r0:r1])
            # global_land_mask needs lon in [-180, 180) and lat in [-90, 90]
            lon2 = np.where(lon2 >= 180, lon2 - 360, lon2)
            self.cache[key] = self.globe.is_land(lat2, lon2)
        return self.cache[key]


# -----------------------------------------------------------------------------
# NetCDF output
# -----------------------------------------------------------------------------
def create_nc(path, var, lon, lat_asc, scale, offset, args, resampling):
    out_name, long_name, units = VARS[var]
    ds = Dataset(path, "w", format="NETCDF4")
    ds.createDimension("time", 12)
    ds.createDimension("lat", len(lat_asc))
    ds.createDimension("lon", len(lon))

    for name, vals, ln, un in (("lat", lat_asc, "latitude", "degrees_north"),
                               ("lon", lon, "longitude", "degrees_east")):
        v = ds.createVariable(name, "f8", (name,))
        v[:] = vals
        v.long_name, v.units = ln, un
    t = ds.createVariable("time", "i8", ("time",))
    t[:] = np.arange(1, 13)
    t.long_name, t.units = "time", "month"

    chunks = (1, min(len(lat_asc), 1080), min(len(lon), 1080))
    v = ds.createVariable(out_name, "f4", ("time", "lat", "lon"), fill_value=FILL,
                          zlib=args.compress > 0, complevel=max(args.compress, 1),
                          shuffle=True, chunksizes=chunks)
    v.long_name, v.units = long_name, units
    v.scale_factor, v.add_offset = scale, offset
    v.set_auto_maskandscale(False)  # we write the raw CHELSA values

    ds.title = f"CHELSA V2.1 {var} climatology {args.period}"
    ds.source = f"{BASE_URL}/{args.period}/{var}/"
    ds.resampling = resampling
    ds.land_mask = "global_land_mask (cell centres)" if not args.no_land_mask else "none"
    ds.history = (f"{datetime.datetime.now().isoformat(timespec='seconds')}: "
                  + " ".join([os.path.basename(sys.argv[0])] + sys.argv[1:]))
    return ds, v


# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
def build_variable(var, args, grid, mask):
    transform, width, height, lon, lat_nu = grid
    out_name = VARS[var][0]
    out_path = os.path.join(args.outdir, f"{out_name}_{args.period}.nc")
    if os.path.exists(out_path) and not args.overwrite:
        print(f"{out_path} exists, skipping (use --overwrite)")
        return
    resampling = args.resampling
    print(f"[{var}] -> {out_path}  ({width} x {height}, resampling={resampling})", flush=True)

    ds = v = None
    tmp_path = out_path + ".part"
    block_rows = max(1, min(height, args.block_rows))
    try:
        for month in range(1, 13):
            src_path, downloaded = fetch(var, month, args.period, args.download_dir)
            with rasterio.open(src_path) as src:
                scale, offset = src.scales[0], src.offsets[0]
                if ds is None:
                    ds, v = create_nc(tmp_path, var, lon, lat_nu[::-1], scale, offset, args, resampling)
                    ds_scale, ds_offset = scale, offset
                elif (scale, offset) != (ds_scale, ds_offset):
                    raise RuntimeError(f"{src_path}: scale/offset {scale}/{offset} differ from month 1")

                with WarpedVRT(src, crs="EPSG:4326", transform=transform, width=width,
                               height=height, resampling=Resampling[resampling],
                               src_nodata=source_nodata(src), nodata=FILL, dtype="float32",
                               warp_mem_limit=args.warp_mem) as vrt:
                    for r0 in range(0, height, block_rows):
                        r1 = min(height, r0 + block_rows)
                        a = vrt.read(1, window=Window(0, r0, width, r1 - r0))
                        a[~np.isfinite(a)] = FILL
                        m = mask.block(r0, r1)
                        if m is not None:
                            a[~m] = FILL
                        # north-up rows r0..r1 -> ascending-lat rows
                        v[month - 1, height - r1:height - r0, :] = a[::-1, :]
            if downloaded and not args.keep_downloads:
                os.remove(src_path)
            print(f"  month {month:02d} done", flush=True)
        ds.close()
        ds = None
        os.replace(tmp_path, out_path)
    finally:
        if ds is not None:
            ds.close()


# Data root: utils/micro_f1/data/ shared with the Julia scripts (override with MICROF1_DATA).
DATA = os.environ.get("MICROF1_DATA",
                      os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
SCALE_DIR = {"0.5deg": "55km", "30s": "1km"}

def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--res", choices=RES, required=True,
                   help="0.5deg (global by default) or 30s (Europe by default)")
    p.add_argument("--outdir", default=None,
                   help="default: utils/micro_f1/data/climatologies/<55km|1km> ")
    p.add_argument("--vars", nargs="+", choices=VARS, default=list(VARS))
    p.add_argument("--period", default="1981-2010", help="CHELSA climatology period (default 1981-2010)")
    p.add_argument("--bbox", nargs=4, type=float, metavar=("W", "S", "E", "N"),
                   help=f"lon/lat box, snapped outwards to the grid (default: global at 0.5deg, "
                        f"Europe {EUROPE} at 30s)")
    p.add_argument("--global", dest="global_", action="store_true", help="whole globe (also at 30s)")
    p.add_argument("--resampling", default="nearest",
                   choices=["nearest", "average", "bilinear", "cubic", "mode", "max", "min", "med"])
    p.add_argument("--download-dir", default=None,
                   help="where the GeoTIFFs are downloaded (default: utils/micro_f1/data/downloads/chelsa)")
    p.add_argument("--keep-downloads", action="store_true", help="keep downloaded GeoTIFFs")
    p.add_argument("--no-land-mask", action="store_true", help="keep ocean values")
    p.add_argument("--compress", type=int, default=1, help="zlib level, 0 = uncompressed (default 1)")
    p.add_argument("--block-rows", type=int, default=1080, help="rows warped/written at a time")
    p.add_argument("--warp-mem", type=int, default=2048, help="GDAL warp memory limit (MB)")
    p.add_argument("--overwrite", action="store_true")
    args = p.parse_args()

    args.outdir = args.outdir or os.path.join(DATA, "climatologies", SCALE_DIR[args.res])
    args.download_dir = args.download_dir or os.path.join(DATA, "downloads", "chelsa")
    os.makedirs(args.outdir, exist_ok=True)
    grid = target_grid(RES[args.res], region(args))
    mask = LandMask(grid[3], grid[4], enabled=not args.no_land_mask)

    env = dict(GDAL_HTTP_MAX_RETRY=5, GDAL_HTTP_RETRY_DELAY=10,
               GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_CACHEMAX=1024)
    with rasterio.Env(**env):
        for var in args.vars:
            build_variable(var, args, grid, mask)


if __name__ == "__main__":
    main()
