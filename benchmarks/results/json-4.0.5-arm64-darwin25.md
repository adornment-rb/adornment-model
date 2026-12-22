Ruby 4.0.5 (arm64-darwin25), 2026-12-22, 3 rounds. Mean iterations per second ± error / objects allocated per call.

### interpreter

| case | parse+validate | parse(freeze)+validate | validate_json | validate_json vs parse+validate |
|---|---|---|---|---|
| flat lax valid (typed) | 1.17M ±8% / 7.0 | 1.20M ±1% / 3.0 | 1.19M ±2% / 7.0 | 1.02x |
| flat lax valid (text) | 734k ±1% / 10.0 | 724k ±1% / 3.0 | 733k ±2% / 10.0 | 1.00x |
| flat lax invalid | 613k ±4% / 7.0 | 597k ±1% / 4.0 | 612k ±0% / 7.0 | 1.00x |
| flat strict valid | 1.18M ±1% / 7.0 | 1.20M ±1% / 3.0 | 1.19M ±1% / 7.0 | 1.01x |
| defaults lax valid (all given) | 1.25M ±3% / 7.0 | 1.27M ±3% / 3.0 | 1.25M ±3% / 7.0 | 1.00x |
| defaults lax valid (defaults used) | 2.07M ±1% / 3.0 | 1.96M ±3% / 3.0 | 1.95M ±1% / 3.0 | 0.94x |
| nested lax valid | 690k ±10% / 13.0 | 713k ±6% / 7.0 | 789k ±1% / 13.0 | 1.14x |
| nested lax invalid | 550k ±1% / 15.0 | 531k ±2% / 12.0 | 598k ±1% / 15.0 | 1.09x |
| array 1000 lax valid | 2.0k ±6% / 4006.0 | 2.0k ±1% / 2006.0 | 2.4k ±3% / 4006.0 | 1.21x |
| array 1000 lax every item invalid | 1.7k ±2% / 5007.0 | 1.7k ±3% / 4007.0 | 2.0k ±1% / 5007.0 | 1.16x |

### YJIT

| case | parse+validate | parse(freeze)+validate | validate_json | validate_json vs parse+validate |
|---|---|---|---|---|
| flat lax valid (typed) | 2.00M ±3% / 7.0 | 2.01M ±3% / 3.0 | 2.02M ±2% / 7.0 | 1.01x |
| flat lax valid (text) | 887k ±1% / 10.0 | 873k ±3% / 3.0 | 1.27M ±3% / 10.0 | 1.43x |
| flat lax invalid | 746k ±2% / 7.0 | 728k ±1% / 4.0 | 984k ±14% / 7.0 | 1.32x |
| flat strict valid | 1.96M ±11% / 7.0 | 2.03M ±3% / 3.0 | 2.01M ±3% / 7.0 | 1.02x |
| defaults lax valid (all given) | 2.13M ±7% / 7.0 | 2.19M ±2% / 3.0 | 2.16M ±3% / 7.0 | 1.01x |
| defaults lax valid (defaults used) | 2.35M ±5% / 3.0 | 2.29M ±3% / 3.0 | 3.76M ±5% / 3.0 | 1.60x |
| nested lax valid | 1.39M ±1% / 13.0 | 1.40M ±7% / 7.0 | 1.43M ±3% / 13.0 | 1.03x |
| nested lax invalid | 649k ±5% / 15.0 | 617k ±6% / 12.0 | 805k ±2% / 15.0 | 1.24x |
| array 1000 lax valid | 4.0k ±5% / 4006.0 | 4.0k ±2% / 2006.0 | 4.4k ±3% / 4006.0 | 1.10x |
| array 1000 lax every item invalid | 1.9k ±1% / 5007.0 | 1.8k ±1% / 4007.0 | 2.3k ±1% / 5007.0 | 1.23x |
