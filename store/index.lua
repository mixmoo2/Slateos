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
      version = "1.2.0",
      description = "Diamond bets, cardinal seats and a touch monitor table.",
      file = "apps/blackjack.lua",
      size = 26323,
      checksum = "53ced79abf213a40",
    },
    {
      id = "roulette",
      name = "Roulette",
      version = "1.1.0",
      description = "Spin a European wheel with diamond bets and 1-4 seats.",
      file = "apps/roulette.lua",
      size = 22318,
      checksum = "6d626b25dd4a21c9",
    },
    {
      id = "poker",
      name = "Poker",
      version = "1.1.0",
      description = "Online 5-card draw and 7-card stud with diamond bets.",
      file = "apps/poker.lua",
      size = 29240,
      checksum = "49e45e90c792eee0",
    },
    {
      id = "battleship",
      name = "Battleship",
      version = "1.0.1",
      description = "Online two-player Battleship over Slate Web.",
      file = "apps/battleship.lua",
      size = 16351,
      checksum = "295c04262e7641b6",
    },
    {
      id = "chess",
      name = "Chess",
      version = "1.0.1",
      description = "Online two-player Chess over Slate Web.",
      file = "apps/chess.lua",
      size = 25054,
      checksum = "3a411aef7c90b32b",
    },
  },
}
