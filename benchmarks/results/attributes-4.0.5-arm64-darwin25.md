Ruby 4.0.5 (arm64-darwin25), 2026-12-22, 3 rounds. An order with 20 lines. Mean microseconds per call ± error / objects allocated per call. A String Hash needs no copy.

### interpreter

| source, engine | copy + validate_to_h | validate_attributes_to_h | validate_attributes |
|---|---|---|---|
| object, codegen | 8.2 ±1% / 44 | 10.1 ±7% / 22 | 10.9 ±1% / 42 |
| object, rules | 8.7 ±8% / 44 | 10.6 ±2% / 22 | 11.5 ±1% / 42 |
| Symbol Hash, codegen | 8.4 ±1% / 44 | 7.8 ±1% / 22 | 8.8 ±1% / 42 |
| Symbol Hash, rules | 8.8 ±3% / 44 | 8.7 ±10% / 22 | 9.5 ±1% / 42 |
| String Hash, codegen | 6.7 ±12% / 22 | 9.2 ±21% / 22 | 9.8 ±2% / 43 |
| String Hash, rules | 6.9 ±0% / 22 | 9.4 ±0% / 22 | 10.7 ±1% / 43 |

### YJIT

| source, engine | copy + validate_to_h | validate_attributes_to_h | validate_attributes |
|---|---|---|---|
| object, codegen | 3.4 ±3% / 44 | 2.2 ±10% / 22 | 2.2 ±1% / 42 |
| object, rules | 3.4 ±1% / 44 | 2.2 ±1% / 22 | 2.3 ±2% / 42 |
| Symbol Hash, codegen | 3.7 ±2% / 44 | 2.4 ±2% / 22 | 2.5 ±2% / 42 |
| Symbol Hash, rules | 3.7 ±3% / 44 | 2.6 ±7% / 22 | 2.6 ±10% / 42 |
| String Hash, codegen | 2.3 ±15% / 22 | 3.2 ±4% / 22 | 3.3 ±1% / 43 |
| String Hash, rules | 2.2 ±3% / 22 | 3.3 ±2% / 22 | 3.4 ±3% / 43 |
