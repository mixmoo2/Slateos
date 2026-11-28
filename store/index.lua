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
      version = "1.1.0",
      description = "Roll the full D&D set: d4, d6, d8, d10, d12, d20 and d100.",
      file = "apps/dice.lua",
      size = 1749,
      checksum = "0704daeba5bfcc77",
    },
    {
      id = "blackjack",
      name = "Blackjack",
      version = "1.1.0",
      description = "Play solo or seat 1-4 players around a touchscreen monitor table.",
      file = "apps/blackjack.lua",
      size = 24656,
      checksum = "32eceacd514f36cd",
    },
    {
      id = "roulette",
      name = "Roulette",
      version = "1.0.0",
      description = "Spin a European wheel with 1-4 touchscreen seats.",
      file = "apps/roulette.lua",
      size = 21603,
      checksum = "f7a3eabae39e91c0",
    },
    {
      id = "poker",
      name = "Poker",
      version = "1.0.0",
      description = "Online 5-card draw and 7-card stud over Slate Web.",
      file = "apps/poker.lua",
      size = 29094,
      checksum = "5a909b888aaee6f6",
    },
    {
      id = "battleship",
      name = "Battleship",
      version = "1.0.0",
      description = "Online two-player Battleship over Slate Web.",
      file = "apps/battleship.lua",
      size = 16369,
      checksum = "2c3b3d2e716a1f28",
    },
    {
      id = "chess",
      name = "Chess",
      version = "1.0.0",
      description = "Online two-player Chess over Slate Web.",
      file = "apps/chess.lua",
      size = 25072,
      checksum = "52525f37bca0c8ad",
    },
  },
}
