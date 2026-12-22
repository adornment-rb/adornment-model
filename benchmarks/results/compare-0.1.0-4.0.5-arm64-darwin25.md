Ruby 4.0.5 (arm64-darwin25), 2026-12-22: before = 0.1.0, after = this version. Medians of 3 rounds, interleaved.

| case | interp. before | interp. after | ratio | YJIT before | YJIT after | ratio | objects before → after |
|---|---|---|---|---|---|---|---|
| flat valid validate | 2.27M | 2.23M | 0.98x | 6.51M | 6.71M | 1.03x | 1 |
| flat valid validate_json | 1.22M | 1.21M | 1.00x | 2.04M | 2.04M | 1.00x | 8 |
| flat valid new | 2.08M | 2.05M | 0.99x | 5.40M | 5.37M | 0.99x | 2 |
| flat valid to_h | 8.86M | 8.00M | 0.90x | 13.92M | 13.79M | 0.99x | 1 |
| flat valid to_wire | 1.08M | 7.51M | 6.97x | 1.51M | 12.31M | 8.15x | 2 → 1 |
| flat valid validate_to_h | 2.34M | 2.31M | 0.99x | 6.10M | 5.97M | 0.98x | 1 |
| flat invalid validate | 813k | 806k | 0.99x | 1.67M | 1.67M | 1.00x | 2 |
| flat invalid validate_json | 607k | 613k | 1.01x | 1.08M | 1.07M | 0.98x | 8 |
| flat invalid new | 307k | 305k | 0.99x | 451k | 445k | 0.99x | 29 |
| nested valid validate | 1.23M | 1.23M | 1.00x | 4.40M | 4.39M | 1.00x | 3 |
| nested valid validate_json | 810k | 782k | 0.97x | 1.48M | 1.47M | 0.99x | 14 |
| nested valid new | 1.13M | 1.14M | 1.01x | 3.92M | 3.94M | 1.01x | 4 |
| nested valid to_h | 4.61M | 4.15M | 0.90x | 8.57M | 8.72M | 1.02x | 3 |
| nested valid to_wire | 508k | 3.86M | 7.60x | 885k | 7.86M | 8.89x | 6 → 3 |
| nested valid validate_to_h | 1.35M | 1.32M | 0.98x | 4.34M | 4.38M | 1.01x | 3 |
| nested invalid validate | 863k | 866k | 1.00x | 2.94M | 2.87M | 0.98x | 8 |
| nested invalid validate_json | 689k | 686k | 1.00x | 1.40M | 1.37M | 0.98x | 15 |
| nested invalid new | 218k | 218k | 1.00x | 402k | 392k | 0.98x | 47 |
| patterns valid validate | 2.18M | 2.18M | 1.00x | 4.55M | 4.66M | 1.02x | 1 |
| patterns valid validate_json | 1.41M | 1.40M | 0.99x | 2.30M | 2.32M | 1.01x | 8 |
| patterns valid new | 2.02M | 2.02M | 1.00x | 3.89M | 3.92M | 1.01x | 2 |
| patterns valid to_h | 13.16M | 11.89M | 0.90x | 20.29M | 20.32M | 1.00x | 1 |
| patterns valid to_wire | 2.16M | 11.37M | 5.27x | 3.17M | 19.21M | 6.06x | 2 → 1 |
| patterns valid validate_to_h | 2.35M | 2.38M | 1.01x | 4.59M | 4.71M | 1.03x | 1 |
| patterns invalid validate | 2.39M | 2.39M | 1.00x | 6.39M | 6.32M | 0.99x | 2 |
| patterns invalid validate_json | 1.62M | 1.61M | 1.00x | 2.98M | 3.00M | 1.00x | 7 |
| patterns invalid new | 622k | 616k | 0.99x | 878k | 883k | 1.01x | 17 |
| recursive valid validate | 26k | 26k | 1.00x | 78k | 78k | 1.01x | 242 |
| recursive valid validate_json | 26k | 26k | 1.00x | 50k | 51k | 1.02x | 485 |
| recursive valid new | 27k | 27k | 1.00x | 77k | 77k | 1.00x | 243 |
| recursive valid to_h | 71k | 70k | 0.99x | 153k | 147k | 0.96x | 242 |
| recursive valid to_wire | 15k | 67k | 4.46x | 24k | 139k | 5.79x | 363 → 242 |
| recursive valid validate_to_h | 28k | 29k | 1.02x | 83k | 82k | 0.98x | 242 |
| recursive invalid validate | 19k | 19k | 1.01x | 47k | 47k | 1.00x | 483 |
| recursive invalid validate_json | 19k | 20k | 1.01x | 35k | 34k | 0.99x | 726 |
| recursive invalid new | 4.6k | 4.6k | 0.99x | 9.0k | 8.8k | 0.98x | 2304 |
| array 1000 valid validate | 2.5k | 2.5k | 0.99x | 6.9k | 6.9k | 0.99x | 2002 |
| array 1000 valid validate_json | 2.4k | 2.4k | 1.03x | 4.4k | 4.2k | 0.96x | 4006 |
| array 1000 valid new | 2.5k | 2.5k | 1.00x | 7.6k | 7.7k | 1.02x | 2003 |
| array 1000 valid to_h | 11k | 10k | 0.98x | 21k | 20k | 0.97x | 1002 |
| array 1000 valid to_wire | 1.6k | 10k | 6.33x | 2.3k | 18k | 7.56x | 2003 → 1002 |
| array 1000 valid validate_to_h | 2.9k | 2.9k | 1.00x | 7.5k | 7.4k | 0.99x | 1002 |
| array 1000 invalid validate | 2.1k | 2.1k | 1.00x | 7.0k | 6.5k | 0.94x | 3003 |
| array 1000 invalid validate_json | 2.1k | 2.1k | 0.98x | 4.2k | 4.7k | 1.11x | 5007 |
| array 1000 invalid new | 555 | 558 | 1.01x | 1.2k | 1.2k | 0.99x | 20011 |

| case (ms) | interp. before | interp. after | YJIT before | YJIT after |
|---|---|---|---|---|
| require | 11.1 | 14.5 | 11.2 | 14.5 |
| compile 1 | 1.2 | 0.8 | 3.0 | 6.2 |
| compile 50 | 57.0 | 36.4 | 55.3 | 32.9 |
| compile 500 | 611.5 | 389.5 | 551.8 | 349.3 |
