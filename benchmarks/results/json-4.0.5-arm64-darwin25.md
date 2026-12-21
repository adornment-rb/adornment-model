Ruby 4.0.5 (arm64-darwin25), 2026-10-22, 3 rounds. Mean iterations per second ± error / objects allocated per call.

### interpreter

| case | parse+validate | parse(freeze)+validate | validate_json | validate_json vs parse+validate |
|---|---|---|---|---|
| flat lax valid (typed) | 1.16M ±5% / 7.0 | 1.19M ±4% / 3.0 | 1.20M ±5% / 7.0 | 1.03x |
| flat lax valid (text) | 725k ±7% / 10.0 | 720k ±7% / 3.0 | 730k ±4% / 10.0 | 1.01x |
| flat lax invalid | 715k ±7% / 7.0 | 694k ±5% / 4.0 | 702k ±6% / 7.0 | 0.98x |
| flat strict valid | 1.18M ±4% / 7.0 | 1.17M ±6% / 3.0 | 1.18M ±4% / 7.0 | 1.00x |
| defaults lax valid (all given) | 1.25M ±4% / 7.0 | 1.24M ±5% / 3.0 | 1.23M ±3% / 7.0 | 0.99x |
| defaults lax valid (defaults used) | 2.00M ±4% / 3.0 | 1.90M ±5% / 3.0 | 1.88M ±3% / 3.0 | 0.94x |
| nested lax valid | 691k ±4% / 13.0 | 712k ±4% / 7.0 | 758k ±5% / 13.0 | 1.10x |
| nested lax invalid | 572k ±5% / 15.0 | 561k ±4% / 12.0 | 620k ±5% / 15.0 | 1.08x |
| array 1000 lax valid | 1.8k ±7% / 4006.0 | 1.7k ±21% / 2006.0 | 2.2k ±16% / 4006.0 | 1.19x |
| array 1000 lax every item invalid | 1.7k ±7% / 5007.0 | 1.7k ±8% / 4007.0 | 2.0k ±3% / 5007.0 | 1.18x |

### YJIT

| case | parse+validate | parse(freeze)+validate | validate_json | validate_json vs parse+validate |
|---|---|---|---|---|
| flat lax valid (typed) | 1.98M ±6% / 7.0 | 2.06M ±5% / 3.0 | 2.01M ±6% / 7.0 | 1.01x |
| flat lax valid (text) | 869k ±6% / 10.0 | 882k ±4% / 3.0 | 958k ±6% / 10.0 | 1.10x |
| flat lax invalid | 828k ±5% / 7.0 | 811k ±6% / 4.0 | 939k ±7% / 7.0 | 1.13x |
| flat strict valid | 1.25M ±7% / 7.0 | 1.27M ±6% / 3.0 | 1.41M ±6% / 7.0 | 1.13x |
| defaults lax valid (all given) | 1.36M ±6% / 7.0 | 1.38M ±7% / 3.0 | 1.46M ±10% / 7.0 | 1.08x |
| defaults lax valid (defaults used) | 4.15M ±6% / 3.0 | 3.68M ±10% / 3.0 | 3.90M ±8% / 3.0 | 0.94x |
| nested lax valid | 1.32M ±8% / 13.0 | 1.39M ±6% / 7.0 | 1.37M ±7% / 13.0 | 1.04x |
| nested lax invalid | 1.21M ±5% / 15.0 | 1.14M ±6% / 12.0 | 1.22M ±7% / 15.0 | 1.01x |
| array 1000 lax valid | 4.0k ±7% / 4006.0 | 4.0k ±4% / 2006.0 | 4.3k ±6% / 4006.0 | 1.07x |
| array 1000 lax every item invalid | 4.0k ±7% / 5007.0 | 3.9k ±5% / 4007.0 | 4.1k ±6% / 5007.0 | 1.02x |
