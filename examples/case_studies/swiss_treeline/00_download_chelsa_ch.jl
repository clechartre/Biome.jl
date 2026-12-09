"""
Download the CHELSA Switzerland (≈90 m) 1981–2010 monthly tas and pr climatologies
(≈3.1 GB) and stack the 12 months into one file per variable:

    data/chelsa_ch_90m/CHELSA_HR_{tas,pr}_highres_1981-2010.nc   (raw units: K, mm/day)

Source: https://os.unil.cloud.switch.ch/chelsa02/chelsa/ch/climatologies/
Karger et al. (2017), Sci. Data 4, 170122, bias-corrected with MeteoSwiss stations.

Cloud cover (clt) is not in the public bucket: request the 90 m clt climatology
from the CHELSA team and save it as
data/chelsa_ch_90m/CHELSA_HR_clt_climatology_1981-2010_formatted.nc.

Already complete files are skipped, so an interrupted run can be restarted.
"""

using Downloads
using NCDatasets
include("common.jl")

const BUCKET = "https://os.unil.cloud.switch.ch/chelsa02"
const PREFIX = "chelsa/ch/climatologies"
const PERIOD = "1981-2010"

"[(url, filename, size)] of the 12 monthly files of `var` (S3 listing)"
function list_monthly_files(var)
    prefix = "$PREFIX/$var/$PERIOD/"
    xml = String(take!(Downloads.download("$BUCKET/?list-type=2&prefix=$prefix", IOBuffer())))
    files = [("$BUCKET/$(m[1])", basename(m[1]), parse(Int, m[2]))
             for m in eachmatch(r"<Key>([^<]+\.nc)</Key>.*?<Size>(\d+)</Size>", xml)]
    @assert length(files) == 12 "Expected 12 monthly $var files under $prefix, found $(length(files))"
    return sort!(files; by = f -> f[2])
end

function fetch_file(url, dest, expected_size)
    isfile(dest) && filesize(dest) == expected_size && return dest
    println("  downloading ", basename(dest))
    Downloads.download(url, dest * ".part")
    filesize(dest * ".part") == expected_size || error("Size mismatch for $(basename(dest)), rerun the script")
    mv(dest * ".part", dest; force=true)
    return dest
end

# Written month by month so the 7980×4037×12 cube never sits in memory
function stack_months(var, monthly_paths, out_path)
    first_ds = NCDataset(monthly_paths[1])
    lon, lat = first_ds["longitude"][:], first_ds["latitude"][:]
    v1 = first_ds[var]
    fill_value = v1.attrib["_FillValue"]
    var_attrib = filter(p -> !(p.first in ("_FillValue", "missing_value")), collect(v1.attrib))
    global_attrib = collect(first_ds.attrib)
    lon_attrib, lat_attrib = collect(first_ds["longitude"].attrib), collect(first_ds["latitude"].attrib)
    crs_attrib = haskey(first_ds, "crs") ? collect(first_ds["crs"].attrib) : nothing
    close(first_ds)

    isfile(out_path) && rm(out_path)
    NCDataset(out_path, "c"; attrib = global_attrib) do ds
        defDim(ds, "longitude", length(lon))
        defDim(ds, "latitude",  length(lat))
        defDim(ds, "time", 12)
        defVar(ds, "longitude", lon, ("longitude",); attrib = lon_attrib)
        defVar(ds, "latitude",  lat, ("latitude",);  attrib = lat_attrib)
        crs_attrib === nothing || defVar(ds, "crs", Int32, (); attrib = crs_attrib)
        defVar(ds, "time", collect(1:12), ("time",); attrib = ["units" => "month", "axis" => "T"])
        out = defVar(ds, var, Float32, ("longitude", "latitude", "time");
                     fillvalue = Float32(fill_value), attrib = var_attrib,
                     deflatelevel = 4, shuffle = true,
                     chunksizes = [min(512, length(lon)), min(512, length(lat)), 1])
        for (m, p) in enumerate(monthly_paths)
            NCDataset(src -> (out.var[:, :, m] = src[var].var[:, :]), p)
        end
    end
    println("  wrote ", out_path)
end

for var in ("tas", "pr")
    rawdir = mkpath(joinpath(CHELSA_DIR, "raw", var))
    paths = [fetch_file(url, joinpath(rawdir, name), sz) for (url, name, sz) in list_monthly_files(var)]
    stack_months(var, paths, joinpath(CHELSA_DIR, "CHELSA_HR_$(var)_highres_$PERIOD.nc"))
end
isfile(CLT_NC) || @warn "Cloud cover is not publicly available; place it at $CLT_NC"
