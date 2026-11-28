-- Slate OS Store catalogue.
--
-- This file is fetched by the Store app. Keep file paths relative to this
-- folder, and update size/checksum whenever an app changes.
return {
  format = 1,
  name = "Slate OS Store",
  updated = "2026-11-28",
  apps = {
    {
      id = "clock",
      name = "Clock",
      version = "1.0.0",
      description = "A large clock with today's date.",
      file = "apps/clock.lua",
      size = 1041,
      checksum = "2cecd852f9b57bbc",
    },
    {
      id = "dice",
      name = "Dice",
      version = "1.0.0",
      description = "Roll a six-sided die with the space bar.",
      file = "apps/dice.lua",
      size = 1000,
      checksum = "e76fda067031cada",
    },
  },
}
