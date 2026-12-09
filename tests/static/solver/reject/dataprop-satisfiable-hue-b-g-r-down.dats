#include "share/atspre_staload.hats"
(* css:src/harmony.bats HUE, copied: see solver_fixtures guards.
   Probe: every guard of HUE_b_g_r_down holds of some values, so `[1 == 2] void` under them is false and rejected *)
dataprop RGB(int, int, int, int) =
  | {r,g,b:nat | r < 256; g < 256; b < 256} RGBc(r * 65536 + g * 256 + b, r, g, b)

dataprop HUE(int, int, int) =
  | {c,r,g,b,lo,hi:int | r >= g; g >= b; r > b;
      lo * (r - b) <= 60 * (g - b); 60 * (g - b) <= hi * (r - b)}
    HUE_r_g_b(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | r >= g; g >= b; r > b;
      lo * (r - b) <= 60 * (g - b) - 360 * (r - b); 60 * (g - b) - 360 * (r - b) <= hi * (r - b)}
    HUE_r_g_b_down(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | r >= g; g >= b; r > b;
      lo * (r - b) <= 60 * (g - b) + 360 * (r - b); 60 * (g - b) + 360 * (r - b) <= hi * (r - b)}
    HUE_r_g_b_up(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | g >= r; r >= b; g > b;
      lo * (g - b) <= 120 * (g - b) - 60 * (r - b); 120 * (g - b) - 60 * (r - b) <= hi * (g - b)}
    HUE_g_r_b(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | g >= r; r >= b; g > b;
      lo * (g - b) <= 120 * (g - b) - 60 * (r - b) - 360 * (g - b); 120 * (g - b) - 60 * (r - b) - 360 * (g - b) <= hi * (g - b)}
    HUE_g_r_b_down(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | g >= r; r >= b; g > b;
      lo * (g - b) <= 120 * (g - b) - 60 * (r - b) + 360 * (g - b); 120 * (g - b) - 60 * (r - b) + 360 * (g - b) <= hi * (g - b)}
    HUE_g_r_b_up(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | g >= b; b >= r; g > r;
      lo * (g - r) <= 120 * (g - r) + 60 * (b - r); 120 * (g - r) + 60 * (b - r) <= hi * (g - r)}
    HUE_g_b_r(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | g >= b; b >= r; g > r;
      lo * (g - r) <= 120 * (g - r) + 60 * (b - r) - 360 * (g - r); 120 * (g - r) + 60 * (b - r) - 360 * (g - r) <= hi * (g - r)}
    HUE_g_b_r_down(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | g >= b; b >= r; g > r;
      lo * (g - r) <= 120 * (g - r) + 60 * (b - r) + 360 * (g - r); 120 * (g - r) + 60 * (b - r) + 360 * (g - r) <= hi * (g - r)}
    HUE_g_b_r_up(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | b >= g; g >= r; b > r;
      lo * (b - r) <= 240 * (b - r) - 60 * (g - r); 240 * (b - r) - 60 * (g - r) <= hi * (b - r)}
    HUE_b_g_r(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | b >= g; g >= r; b > r;
      lo * (b - r) <= 240 * (b - r) - 60 * (g - r) - 360 * (b - r); 240 * (b - r) - 60 * (g - r) - 360 * (b - r) <= hi * (b - r)}
    HUE_b_g_r_down(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | b >= g; g >= r; b > r;
      lo * (b - r) <= 240 * (b - r) - 60 * (g - r) + 360 * (b - r); 240 * (b - r) - 60 * (g - r) + 360 * (b - r) <= hi * (b - r)}
    HUE_b_g_r_up(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | b >= r; r >= g; b > g;
      lo * (b - g) <= 240 * (b - g) + 60 * (r - g); 240 * (b - g) + 60 * (r - g) <= hi * (b - g)}
    HUE_b_r_g(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | b >= r; r >= g; b > g;
      lo * (b - g) <= 240 * (b - g) + 60 * (r - g) - 360 * (b - g); 240 * (b - g) + 60 * (r - g) - 360 * (b - g) <= hi * (b - g)}
    HUE_b_r_g_down(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | b >= r; r >= g; b > g;
      lo * (b - g) <= 240 * (b - g) + 60 * (r - g) + 360 * (b - g); 240 * (b - g) + 60 * (r - g) + 360 * (b - g) <= hi * (b - g)}
    HUE_b_r_g_up(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | r >= b; b >= g; r > g;
      lo * (r - g) <= 360 * (r - g) - 60 * (b - g); 360 * (r - g) - 60 * (b - g) <= hi * (r - g)}
    HUE_r_b_g(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | r >= b; b >= g; r > g;
      lo * (r - g) <= 360 * (r - g) - 60 * (b - g) - 360 * (r - g); 360 * (r - g) - 60 * (b - g) - 360 * (r - g) <= hi * (r - g)}
    HUE_r_b_g_down(c, lo, hi) of RGB(c, r, g, b)
  | {c,r,g,b,lo,hi:int | r >= b; b >= g; r > g;
      lo * (r - g) <= 360 * (r - g) - 60 * (b - g) + 360 * (r - g); 360 * (r - g) - 60 * (b - g) + 360 * (r - g) <= hi * (r - g)}
    HUE_r_b_g_up(c, lo, hi) of RGB(c, r, g, b)

prfn satisfiable_hue_b_g_r_down {c,r,g,b,lo,hi:int | b >= g; g >= r; b > r; lo * (b - r) <= 240 * (b - r) - 60 * (g - r) - 360 * (b - r); 240 * (b - r) - 60 * (g - r) - 360 * (b - r) <= hi * (b - r)} (): [1 == 2] void = ()
