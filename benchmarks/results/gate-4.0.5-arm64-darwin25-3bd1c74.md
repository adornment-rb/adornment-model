Ruby 4.0.5 (arm64-darwin25), 5 rounds, A = adornment-model at 7c1f53d, B = adornment-model at 3bd1c74, load ≤ 3.0 (max seen 2.64).
B/A and A'/A: medians over rounds of the per-round ratios; band floor: the lowest A'/A of any round; noisy: A'/A median outside 1 ± 0.03 (not judged).

### interpreter

| case | A ips | B ips | B/A | A'/A | band floor | allocs A / B | |
|---|---|---|---|---|---|---|---|
| flat valid validate | 2291254 | 2275096 | 0.993 | 1.003 | 0.993 | 1.0 / 1.0 | pass |
| flat valid validate! | 2131263 | 2125508 | 0.999 | 0.993 | 0.986 | 1.0 / 1.0 | pass |
| flat valid validate_json | 1237952 | 1235929 | 1.004 | 0.994 | 0.991 | 8.0 / 8.0 | pass |
| flat valid new | 2006217 | 2006431 | 1.002 | 0.995 | 0.989 | 2.0 / 2.0 | pass |
| flat valid to_h | 8927250 | 8797087 | 0.986 | 0.992 | 0.956 | 1.0 / 1.0 | pass |
| flat invalid validate | 1013889 | 1008823 | 0.996 | 1.000 | 0.979 | 2.0 / 2.0 | pass |
| flat invalid validate! | 334359 | 332008 | 0.992 | 0.997 | 0.986 | 28.0 / 28.0 | pass |
| flat invalid validate_json | 743744 | 741498 | 0.998 | 1.001 | 0.992 | 8.0 / 8.0 | pass |
| flat invalid new | 330154 | 328667 | 0.993 | 0.995 | 0.991 | 29.0 / 29.0 | pass |
| nested valid validate | 1226355 | 1230138 | 0.997 | 0.999 | 0.994 | 3.0 / 3.0 | pass |
| nested valid validate! | 1153479 | 1155149 | 1.001 | 1.006 | 0.997 | 3.0 / 3.0 | pass |
| nested valid validate_json | 810702 | 813981 | 1.003 | 1.005 | 0.986 | 14.0 / 14.0 | pass |
| nested valid new | 1120624 | 1118122 | 1.000 | 1.001 | 0.998 | 4.0 / 4.0 | pass |
| nested valid to_h | 4645151 | 4689007 | 1.005 | 0.997 | 0.989 | 3.0 / 3.0 | pass |
| nested invalid validate | 938547 | 935754 | 0.998 | 1.004 | 0.998 | 8.0 / 8.0 | pass |
| nested invalid validate! | 227069 | 226817 | 0.999 | 0.997 | 0.994 | 46.0 / 46.0 | pass |
| nested invalid validate_json | 716389 | 723772 | 1.018 | 1.010 | 1.000 | 15.0 / 15.0 | pass |
| nested invalid new | 225080 | 224661 | 1.002 | 0.998 | 0.986 | 47.0 / 47.0 | pass |
| patterns valid validate | 2203966 | 2215302 | 0.996 | 1.003 | 0.998 | 1.0 / 1.0 | FAIL |
| patterns valid validate! | 2068457 | 2069709 | 1.000 | 1.001 | 0.993 | 1.0 / 1.0 | pass |
| patterns valid validate_json | 1419250 | 1437725 | 1.013 | 1.002 | 0.988 | 8.0 / 8.0 | pass |
| patterns valid new | 1937968 | 1951636 | 1.006 | 1.003 | 1.000 | 2.0 / 2.0 | pass |
| patterns valid to_h | 13411742 | 13419646 | 1.015 | 0.992 | 0.965 | 1.0 / 1.0 | pass |
| patterns invalid validate | 2568013 | 2576265 | 1.000 | 1.007 | 0.985 | 2.0 / 2.0 | pass |
| patterns invalid validate! | 632192 | 631925 | 1.000 | 1.000 | 0.996 | 16.0 / 16.0 | pass |
| patterns invalid validate_json | 1703941 | 1707640 | 0.999 | 1.011 | 0.998 | 7.0 / 7.0 | pass |
| patterns invalid new | 619084 | 621758 | 1.004 | 1.003 | 0.999 | 17.0 / 17.0 | pass |
| recursive valid validate | 25948 | 26063 | 1.004 | 1.004 | 1.000 | 242.0 / 242.0 | pass |
| recursive valid validate! | 25904 | 26045 | 1.007 | 1.005 | 0.996 | 242.0 / 242.0 | pass |
| recursive valid validate_json | 25391 | 25590 | 1.000 | 1.006 | 0.990 | 485.0 / 485.0 | pass |
| recursive valid new | 25645 | 25797 | 1.012 | 1.005 | 0.998 | 243.0 / 243.0 | pass |
| recursive valid to_h | 74088 | 74263 | 1.005 | 0.992 | 0.979 | 242.0 / 242.0 | pass |
| recursive invalid validate | 19193 | 19045 | 0.998 | 0.999 | 0.999 | 483.0 / 483.0 | FAIL |
| recursive invalid validate! | 4762 | 4762 | 1.001 | 0.999 | 0.995 | 2303.0 / 2303.0 | pass |
| recursive invalid validate_json | 18818 | 18771 | 0.996 | 0.998 | 0.981 | 726.0 / 726.0 | pass |
| recursive invalid new | 4729 | 4763 | 1.005 | 1.000 | 0.998 | 2304.0 / 2304.0 | pass |
| array 1000 valid validate | 2474 | 2483 | 1.006 | 1.010 | 0.993 | 2002.0 / 2002.0 | pass |
| array 1000 valid validate! | 2479 | 2490 | 1.004 | 1.003 | 0.984 | 2002.0 / 2002.0 | pass |
| array 1000 valid validate_json | 2367 | 2371 | 0.995 | 1.001 | 0.982 | 4006.0 / 4006.0 | pass |
| array 1000 valid new | 2482 | 2494 | 1.008 | 1.004 | 0.983 | 2003.0 / 2003.0 | pass |
| array 1000 valid to_h | 10297 | 10631 | 1.034 | 1.001 | 0.976 | 1002.0 / 1002.0 | pass |
| array 1000 invalid validate | 2210 | 2239 | 1.014 | 1.003 | 0.963 | 3003.0 / 3003.0 | pass |
| array 1000 invalid validate! | 583 | 586 | 1.005 | 1.008 | 0.997 | 20010.0 / 20010.0 | pass |
| array 1000 invalid validate_json | 2093 | 2089 | 0.996 | 1.007 | 1.000 | 5007.0 / 5007.0 | FAIL |
| array 1000 invalid new | 582 | 585 | 1.003 | 1.002 | 0.996 | 20011.0 / 20011.0 | pass |

Information only (the baseline has no such type): B, median over rounds.

| case | B ips | allocs per call |
|---|---|---|
| info any 1KB valid validate | 95027 | 45.0 |
| info any 1KB valid validate_json | 72919 | 126.0 |
| info any 1KB invalid validate | 92669 | 47.0 |
| info any 1KB invalid validate_json | 70849 | 128.0 |
| info map 20 valid validate | 265957 | 4.0 |
| info map 20 valid validate_json | 205469 | 8.0 |
| info map 20 invalid validate | 160897 | 25.0 |
| info map 20 invalid validate_json | 136286 | 29.0 |

### yjit

| case | A ips | B ips | B/A | A'/A | band floor | allocs A / B | |
|---|---|---|---|---|---|---|---|
| flat valid validate | 6931070 | 7031608 | 1.011 | 1.015 | 0.987 | 1.0 / 1.0 | pass |
| flat valid validate! | 6315155 | 6360840 | 1.000 | 1.016 | 0.996 | 1.0 / 1.0 | pass |
| flat valid validate_json | 2023564 | 2076106 | 1.027 | 1.026 | 1.000 | 8.0 / 8.0 | pass |
| flat valid new | 5147462 | 5195016 | 0.997 | 1.005 | 0.999 | 2.0 / 2.0 | FAIL |
| flat valid to_h | 14403890 | 14543103 | 1.008 | 1.020 | 0.982 | 1.0 / 1.0 | pass |
| flat invalid validate | 2125156 | 2154146 | 1.007 | 1.008 | 0.970 | 2.0 / 2.0 | pass |
| flat invalid validate! | 486460 | 480279 | 0.983 | 1.001 | 0.970 | 28.0 / 28.0 | pass |
| flat invalid validate_json | 1257180 | 1266853 | 1.010 | 1.018 | 0.977 | 8.0 / 8.0 | pass |
| flat invalid new | 473267 | 475440 | 0.999 | 0.997 | 0.982 | 29.0 / 29.0 | pass |
| nested valid validate | 4634666 | 4656798 | 1.009 | 1.010 | 0.967 | 3.0 / 3.0 | pass |
| nested valid validate! | 4281987 | 4070177 | 0.953 | 1.005 | 0.975 | 3.0 / 3.0 | FAIL |
| nested valid validate_json | 995101 | 993918 | 0.998 | 0.997 | 0.988 | 14.0 / 14.0 | pass |
| nested valid new | 1211340 | 3765115 | 3.084 | 1.002 | 0.999 | 4.0 / 4.0 | pass |
| nested valid to_h | 7341916 | 8403729 | 1.156 | 1.004 | 0.980 | 3.0 / 3.0 | pass |
| nested invalid validate | 3070589 | 3061147 | 0.985 | 0.996 | 0.960 | 8.0 / 8.0 | pass |
| nested invalid validate! | 399678 | 394431 | 0.988 | 0.998 | 0.984 | 46.0 / 46.0 | pass |
| nested invalid validate_json | 903485 | 901857 | 1.003 | 1.001 | 0.975 | 15.0 / 15.0 | pass |
| nested invalid new | 311899 | 389503 | 1.254 | 1.007 | 0.987 | 47.0 / 47.0 | pass |
| patterns valid validate | 4808717 | 4818104 | 1.000 | 0.998 | 0.989 | 1.0 / 1.0 | pass |
| patterns valid validate! | 4439676 | 4182468 | 0.941 | 0.993 | 0.954 | 1.0 / 1.0 | FAIL |
| patterns valid validate_json | 1772205 | 1767507 | 1.001 | 0.990 | 0.971 | 8.0 / 8.0 | pass |
| patterns valid new | 2084162 | 3831327 | 1.847 | 0.994 | 0.959 | 2.0 / 2.0 | pass |
| patterns valid to_h | 21015405 | 21042862 | 1.003 | 1.013 | 0.996 | 1.0 / 1.0 | pass |
| patterns invalid validate | 6807384 | 6866408 | 1.014 | 1.019 | 1.000 | 2.0 / 2.0 | pass |
| patterns invalid validate! | 899532 | 874480 | 0.973 | 1.002 | 0.981 | 16.0 / 16.0 | FAIL |
| patterns invalid validate_json | 2225218 | 2242666 | 1.002 | 0.999 | 0.947 | 7.0 / 7.0 | pass |
| patterns invalid new | 699919 | 859983 | 1.229 | 1.003 | 0.993 | 17.0 / 17.0 | pass |
| recursive valid validate | 78630 | 79085 | 1.009 | 1.013 | 0.988 | 242.0 / 242.0 | pass |
| recursive valid validate! | 78699 | 78766 | 1.003 | 1.002 | 0.982 | 242.0 / 242.0 | pass |
| recursive valid validate_json | 40083 | 40208 | 1.004 | 1.008 | 0.982 | 485.0 / 485.0 | pass |
| recursive valid new | 27583 | 78861 | 2.863 | 1.001 | 0.994 | 243.0 / 243.0 | pass |
| recursive valid to_h | 120739 | 147374 | 1.222 | 1.023 | 0.980 | 242.0 / 242.0 | pass |
| recursive invalid validate | 47992 | 48949 | 1.022 | 1.011 | 0.981 | 483.0 / 483.0 | pass |
| recursive invalid validate! | 9339 | 9480 | 1.017 | 1.023 | 0.977 | 2303.0 / 2303.0 | pass |
| recursive invalid validate_json | 28707 | 28783 | 1.006 | 1.001 | 0.983 | 726.0 / 726.0 | pass |
| recursive invalid new | 7283 | 9464 | 1.300 | 0.991 | 0.986 | 2304.0 / 2304.0 | pass |
| array 1000 valid validate | 7095 | 7166 | 1.018 | 1.020 | 1.000 | 2002.0 / 2002.0 | pass |
| array 1000 valid validate! | 7151 | 7166 | 1.012 | 1.016 | 1.000 | 2002.0 / 2002.0 | pass |
| array 1000 valid validate_json | 2601 | 2603 | 0.996 | 1.001 | 0.988 | 4006.0 / 4006.0 | pass |
| array 1000 valid new | 2646 | 7233 | 2.754 | 0.996 | 0.985 | 2003.0 / 2003.0 | pass |
| array 1000 valid to_h | 18615 | 22871 | 1.223 | 1.005 | 0.946 | 1002.0 / 1002.0 | pass |
| array 1000 invalid validate | 6845 | 6898 | 1.007 | 1.010 | 1.000 | 3003.0 / 3003.0 | pass |
| array 1000 invalid validate! | 1143 | 1142 | 1.006 | 0.998 | 0.982 | 20010.0 / 20010.0 | pass |
| array 1000 invalid validate_json | 2363 | 2353 | 0.985 | 1.000 | 0.985 | 5007.0 / 5007.0 | FAIL |
| array 1000 invalid new | 873 | 1149 | 1.324 | 1.000 | 0.986 | 20011.0 / 20011.0 | pass |

Information only (the baseline has no such type): B, median over rounds.

| case | B ips | allocs per call |
|---|---|---|
| info any 1KB valid validate | 171795 | 45.0 |
| info any 1KB valid validate_json | 114744 | 126.0 |
| info any 1KB invalid validate | 167360 | 47.0 |
| info any 1KB invalid validate_json | 113044 | 128.0 |
| info map 20 valid validate | 732059 | 4.0 |
| info map 20 valid validate_json | 223602 | 8.0 |
| info map 20 invalid validate | 445505 | 25.0 |
| info map 20 invalid validate_json | 157239 | 29.0 |

Gate: FAIL (8): interpreter patterns valid validate, interpreter recursive invalid validate, interpreter array 1000 invalid validate_json, yjit flat valid new, yjit nested valid validate!, yjit patterns valid validate!, yjit patterns invalid validate!, yjit array 1000 invalid validate_json
