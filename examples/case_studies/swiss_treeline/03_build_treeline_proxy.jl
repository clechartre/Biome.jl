"""
Observed treeline proxy from Copernicus Tree Cover Density (TCD 2012, 100 m).

  1. Elevation grid reprojected to EPSG:2056; TCD resampled onto it (nearest).
  2. Forest = TCD_MIN <= TCD <= 100 (250/254 are no-data codes).
  3. Forest boundary = forest .& .!erode(forest).
  4. In each WIN×WIN window (step STRIDE) keep the highest boundary pixel.
  5. Drop points below ELEV_MIN.

    julia --project=. 03_build_treeline_proxy.jl [tcd_min ...]      (default 10 30 50 70)
    ELEV_MIN=1500 julia --project=. 03_build_treeline_proxy.jl 30   (main text)

Writes data/treeline/treeline_proxy_boundary_win20_stride8_tcd<T>[_zmin<z>].tif
"""

using Rasters, ImageMorphology
using GeoFormatTypes: EPSG
include("common.jl")

const WIN      = 20
const STRIDE   = 8
const ELEV_MIN = parse(Float64, get(ENV, "ELEV_MIN", "700"))

function window_max(cand::AbstractMatrix{Bool}, E::AbstractMatrix{Float64}; win=WIN, stride=STRIDE)
    out = falses(size(cand)); n1, n2 = size(cand)
    for i in 1:stride:max(1, n1 - win + 1), j in 1:stride:max(1, n2 - win + 1)
        best = -Inf; bi = 0; bj = 0
        for ii in i:min(i + win - 1, n1), jj in j:min(j + win - 1, n2)
            if cand[ii, jj] && !isnan(E[ii, jj]) && E[ii, jj] > best
                best = E[ii, jj]; bi = ii; bj = jj
            end
        end
        bi > 0 && (out[bi, bj] = true)
    end
    return out
end

function build_proxy(T, E; tcd_min, elev_min=ELEV_MIN)
    forest = (T .>= tcd_min) .& (T .<= 100)
    bnd    = forest .& .!erode(forest)
    return window_max(bnd .& (E .>= elev_min), E)
end

elev = resample(Raster(ELEV_NC; lazy=false); crs=EPSG(2056), method="bilinear")
tcd  = resample(Raster(TCD_NC;  lazy=false); to=elev, method="near")
E = Float64.(coalesce.(collect(elev), NaN))
T = coalesce.(collect(tcd), -1)

save_proxy(path, m) = write(path, Raster(UInt8.(m), dims(elev); name="treeline_proxy");
                            driver="GTiff", options=Dict("COMPRESS" => "LZW"), force=true)

thresholds = isempty(ARGS) ? [10, 30, 50, 70] : parse.(Int, ARGS)
mkpath(TREELINE_DIR)
for t in thresholds
    m   = build_proxy(T, E; tcd_min=t)
    out = joinpath(TREELINE_DIR, "treeline_proxy_boundary_win$(WIN)_stride$(STRIDE)_tcd$(t)" * (ELEV_MIN == 700 ? "" : "_zmin$(Int(ELEV_MIN))") * ".tif")
    save_proxy(out, m)
    zs = E[m]
    println("tcd ≥ $(lpad(t, 2)) %: N=$(lpad(count(m), 5))  mean elev=$(round(sum(zs)/length(zs), digits=0)) m  → ", out)
end
