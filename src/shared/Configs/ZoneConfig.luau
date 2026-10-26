local ZoneConfig = {}

ZoneConfig.CHECK_INTERVAL = 0.05

-- Studs below WorldConfig.GroundHeight that count as fallen out of the map:
-- ZoneTrackerService teleports them home well before FallenPartsDestroyHeight
-- would kill them. A carried animal is lost, not banked - otherwise jumping
-- off the map's edge would be a guard-free way to steal one.
ZoneConfig.FALL_OUT_DEPTH = 50

ZoneConfig.Zones = {
	Animals = "Animals",
	Bases = "Bases",
}

return ZoneConfig
