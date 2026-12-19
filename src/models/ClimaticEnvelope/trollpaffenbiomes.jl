# ---------------------------------------------------------------------------
# Troll-Paffen climate classification (Julia port)
#
# Adapted from SAGA GIS "Climate Classification" tool
# (climate_classification.cpp, SAGA — System for Automated Geoscientific
# Analyses, Tool Library: climate_tools)
#
# Original C++ implementation:
#   Copyright (C) 2018 Olaf Conrad
#   Institute of Geography, University of Hamburg, Germany
#   https://github.com/saga-gis/saga-gis
#
# This file is a derivative work, translated and adapted to Julia by
# Capucine Marie Sophie Lechartre, 2026. Modifications include: restructured helper functions,
# adapted to NamedTuple input, vectorized monthly array indexing.
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details. see <https://www.gnu.org/licenses/>.
# ---------------------------------------------------------------------------

# Third-Party
using Statistics

"""
    runmodel(m::TrollPaffenModel, vars_in::Vector{<:Union{<:Real,<:Int}}, args...; kwargs...)

Quickly classify the climate according to the Troll‑Paffen scheme using 12 months of temperature and precipitation.

# Arguments
- `m::TrollPaffenModel`  
  Model instance (for dispatch only).
- `vars_in::Vector{Union{T,U}}`  
  Length‑28 vector where:
  - indices 5–16: monthly mean temperatures (T<:Real)
  - indices 17–28: monthly total precipitation (T<:Real)
- `args..., kwargs...`  
  Ignored extra arguments.

# Returns
- `output::Vector{Any}` (length 50)  
  All zeros except:
  - `output[1]`: integer code (1–38) of the identified Troll‑Paffen climate zone.

# Notes
- Uses utility functions `get_growing_degree_days`, `get_humid_months`, and `is_between`.
- Zones range from polar ice‑deserts through tropical rain‑forest, with `38` = Not Classified.
"""

function runmodel(m::TrollPaffenModel, input_variables::NamedTuple, args...; kwargs...)

    # Define Troll-Paffen climate zones with numerical values and descriptions
    TROLL = Dict(
        :TP_I_1    => 1,  # Polar ice-deserts
        :TP_I_2    => 2,  # Polar frost-debris belt
        :TP_I_3    => 3,  # Tundra
        :TP_I_4    => 4,  # Sub-polar tussock grassland and moors
        :TP_II_1   => 5,  # Oceanic humid coniferous woods
        :TP_II_2   => 6,  # Continental coniferous woods
        :TP_II_3   => 7,  # Highly continental dry coniferous woods
        :TP_III_1  => 8,  # Evergreen broad-leaved and mixed woods
        :TP_III_2  => 9,  # Oceanic deciduous broad-leaved and mixed woods
        :TP_III_3  => 10, # Sub-oceanic deciduous broad-leaved and mixed woods
        :TP_III_4  => 11, # Sub-continental deciduous broad-leaved and mixed woods
        :TP_III_5  => 12, # Continental deciduous broad-leaved and mixed woods as well as wooded steppe
        :TP_III_6  => 13, # Highly continental deciduous broad-leaved and mixed woods as well as wooded steppe
        :TP_III_7  => 14, # Deciduous broad-leaved and mixed wood and wooded steppe
        :TP_III_7a => 15, # Thermophile dry wood and wooded steppe
        :TP_III_8  => 16, # Humid deciduous broad-leaved and mixed wood
        :TP_III_9  => 17, # High grass-steppe with perennial herbs
        :TP_III_9a => 18, # Humid steppe with mild winters
        :TP_III_10 => 19, # Short grass-, dwarf shrub-, or thorn-steppe
        :TP_III_10a=> 20, # Steppe with short grass, dwarf shrubs, and thorns
        :TP_III_11 => 21, # Central and East-Asian grass and dwarf shrub steppe
        :TP_III_12 => 22, # Semi-desert and desert with cold winters
        :TP_III_12a=> 23, # Semi-desert and desert with mild winters
        :TP_IV_1   => 24, # Sub-tropical hard-leaved and coniferous wood
        :TP_IV_2   => 25, # Sub-tropical grass and shrub-steppe
        :TP_IV_3   => 26, # Sub-tropical thorn- and succulents-steppe
        :TP_IV_4   => 27, # Sub-tropical steppe with short grass
        :TP_IV_5   => 28, # Sub-tropical semi-deserts and deserts
        :TP_IV_6   => 29, # Sub-tropical high-grassland
        :TP_IV_7   => 30, # Sub-tropical humid forests
        :TP_V_1    => 31, # Evergreen tropical rain forest
        :TP_V_2    => 32, # Rain-green humid forest
        :TP_V_2a   => 33, # Half-deciduous transition wood
        :TP_V_3    => 34, # Rain-green dry wood and savannah
        :TP_V_4    => 35, # Tropical thorn-succulent wood and savannah
        :TP_V_4a   => 36, # Tropical dry climates with humid months in winter
        :TP_V_5    => 37, # Tropical semi-deserts and deserts
        :NA        => 38  # Not Classified
    )

    # Extract temperature and precipitation data
    (; tas, pr) = input_variables

    # Handle Missing data 
    if any(ismissing, tas) || any(ismissing, pr)
        return (troll_zone = TROLL[:NA],)
    end

    # Calculate statistics
    tas_max = maximum(tas)
    tas_min = minimum(tas)
    tas_mean = mean(tas)
    tas_range = tas_max - tas_min
    pr_sum = sum(pr)

    # Calculate Growing Degree Days
    nVegDays = get_growing_degree_days(tas, 5.0)

    # Calculate Humid Months
    nHumid = get_humid_months(tas, pr)

    # Determine if in northern hemisphere
    bNorth = sum(tas[4:9]) > sum(tas[10:12]) + sum(tas[1:2])

    # Determine classification
    zone =
        if tas_max < 0
            TROLL[:TP_I_1]
        elseif tas_max < 6
            TROLL[:TP_I_2]
        elseif tas_max < 12 && tas_min < -8
            TROLL[:TP_I_3]
        elseif tas_max < 12 && tas_min >= -8 && tas_range < 13
            TROLL[:TP_I_4]

        elseif tas_max < 15 && tas_min >= -3 && tas_min < 2 && is_between(nVegDays, 120, 180)
            TROLL[:TP_II_1]
        elseif tas_max < 20 && tas_range < 40 && is_between(nVegDays, 100, 150)
            TROLL[:TP_II_2]
        elseif tas_max < 20 && tas_range >= 40
            TROLL[:TP_II_3]

        elseif tas_min >= -3 && tas_min < 2 && nVegDays >= 200
            TROLL[:TP_III_3]
        elseif tas_max < 15 && is_between(tas_min, 2, 10) && tas_range < 10
            TROLL[:TP_III_1]
        elseif tas_max < 20 && tas_min >= 2 && tas_range < 16
            TROLL[:TP_III_2]
        elseif tas_max < 20 && is_between(tas_range, 20, 30) && is_between(nVegDays, 160, 210)
            TROLL[:TP_III_4]
        elseif tas_max < 20 && is_between(tas_min, -20, -10) && is_between(tas_range, 30, 40) && is_between(nVegDays, 150, 180)
            TROLL[:TP_III_5]
        elseif tas_max >= 20 && is_between(tas_min, -30, -10) && tas_range > 40
            TROLL[:TP_III_6]

        elseif tas_min < 0
            if nHumid >= 6
                TROLL[:TP_III_9]
            elseif pr[3] + pr[4] + pr[5] < pr[6] + pr[7] + pr[8]
                TROLL[:TP_III_10]
            else
                TROLL[:TP_III_9a]
            end
        elseif tas_min < 6
            TROLL[:TP_III_12a]

        elseif tas_min > 0 && tas_mean > 18.3
            if nHumid > 9.5
                TROLL[:TP_V_1]
            elseif nHumid > 7
                !bNorth ? TROLL[:TP_V_2a] : TROLL[:TP_V_2]
            elseif nHumid > 4.5
                TROLL[:TP_V_3]
            elseif nHumid > 2
                !bNorth ? TROLL[:TP_V_4a] : TROLL[:TP_V_4]
            else
                TROLL[:TP_V_5]
            end
        else
            TROLL[:NA]
        end

    return (troll_zone = zone,)
end

# Utility functions
function is_between(x, low, high)
    return low <= x <= high
end

function get_growing_degree_days(tas::AbstractVector{<:Union{Missing, Real}}, base_temp::Real)
    return sum(max(t - base_temp, zero(t)) for t in tas)
end

function get_humid_months(tas::AbstractVector{<:Union{Missing, Real}}, pr::AbstractVector{<:Union{Missing, Real}})
    # Inputs may carry a Missing eltype even after the fill values are put in
    T = nonmissingtype(promote_type(eltype(tas), eltype(pr)))
    tas_daily = daily_interp!(Vector{T}(undef, 365), convert(Vector{T}, tas))
    pr_daily = daily_interp!(Vector{T}(undef, 365), convert(Vector{T}, pr))
    humid_days = sum(pr_daily[i] > 2 * tas_daily[i] for i in 1:365)
    return humid_days * 12.0 / 365.0
end

