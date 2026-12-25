Ruby 4.0.5 (arm64-darwin25), 2026-12-25, 3 rounds. Mean iterations per second ± error / objects allocated per call.

### interpreter

| case | parse+validate | parse(freeze)+validate | validate_json | validate_json vs parse+validate |
|---|---|---|---|---|
| flat lax valid (typed) | 1.21M ±1% / 7.0 | 1.22M ±1% / 3.0 | 1.20M ±2% / 7.0 | 1.00x |
| flat lax valid (text) | 753k ±1% / 10.0 | 741k ±1% / 3.0 | 741k ±1% / 10.0 | 0.98x |
| flat lax invalid | 904k ±2% / 7.0 | 864k ±3% / 4.0 | 880k ±3% / 7.0 | 0.97x |
| flat strict valid | 1.05M ±34% / 7.0 | 1.22M ±1% / 3.0 | 1.18M ±4% / 7.0 | 1.13x |
| defaults lax valid (all given) | 1.28M ±4% / 7.0 | 1.31M ±1% / 3.0 | 1.28M ±2% / 7.0 | 1.00x |
| defaults lax valid (defaults used) | 2.05M ±1% / 3.0 | 1.95M ±1% / 3.0 | 1.93M ±1% / 3.0 | 0.94x |
| nested lax valid | 717k ±1% / 13.0 | 694k ±24% / 7.0 | 784k ±4% / 13.0 | 1.09x |
| nested lax invalid | 559k ±3% / 15.0 | 547k ±3% / 12.0 | 609k ±7% / 15.0 | 1.09x |
| array 1000 lax valid | 2.0k ±4% / 4006.0 | 2.0k ±4% / 2006.0 | 2.3k ±4% / 4006.0 | 1.16x |
| array 1000 lax every item invalid | 1.7k ±6% / 5007.0 | 1.6k ±22% / 4007.0 | 2.0k ±4% / 5007.0 | 1.19x |

### YJIT

| case | parse+validate | parse(freeze)+validate | validate_json | validate_json vs parse+validate |
|---|---|---|---|---|
| flat lax valid (typed) | 1.99M ±4% / 7.0 | 2.02M ±2% / 3.0 | 1.98M ±2% / 7.0 | 1.00x |
| flat lax valid (text) | 1.33M ±2% / 10.0 | 1.31M ±4% / 3.0 | 1.34M ±2% / 10.0 | 1.01x |
| flat lax invalid | 1.65M ±2% / 7.0 | 1.60M ±2% / 4.0 | 1.67M ±2% / 7.0 | 1.01x |
| flat strict valid | 1.99M ±3% / 7.0 | 2.02M ±2% / 3.0 | 2.02M ±2% / 7.0 | 1.01x |
| defaults lax valid (all given) | 2.16M ±2% / 7.0 | 2.18M ±2% / 3.0 | 2.17M ±2% / 7.0 | 1.00x |
| defaults lax valid (defaults used) | 4.19M ±3% / 3.0 | 3.82M ±3% / 3.0 | 4.19M ±3% / 3.0 | 1.00x |
| nested lax valid | 1.35M ±1% / 13.0 | 1.38M ±2% / 7.0 | 1.42M ±1% / 13.0 | 1.05x |
| nested lax invalid | 1.20M ±1% / 15.0 | 1.14M ±10% / 12.0 | 1.24M ±2% / 15.0 | 1.04x |
| array 1000 lax valid | 4.1k ±1% / 4006.0 | 4.0k ±1% / 2006.0 | 4.5k ±1% / 4006.0 | 1.09x |
| array 1000 lax every item invalid | 4.0k ±2% / 5007.0 | 3.9k ±2% / 4007.0 | 4.3k ±2% / 5007.0 | 1.07x |
