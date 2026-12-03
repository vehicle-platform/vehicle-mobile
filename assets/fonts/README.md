# Bundled fonts (D-130, replaced by D-152 item 6)

Both families are licensed under the SIL Open Font License 1.1 (each `OFL.txt` sits next to its font files). They are bundled as assets and never fetched at runtime, so the app works offline and on web.

| Family | Use | Source revision | Licence | Source |
|---|---|---|---|---|
| Chakra Petch | screen and app-bar titles, the KANTHAKA wordmark (SemiBold 600, Bold 700) | static TTFs from google/fonts `ofl/chakrapetch` at commit ea38d571f5afd617cab890d5e86377c75ced3e99 | SIL OFL 1.1, copyright 2018 The Chakra Petch Project Authors | https://github.com/google/fonts/tree/main/ofl/chakrapetch |
| Archivo | body text (normal width), numbers and readouts (`wdth` 70, tabular figures), the launch quote | variable font `wdth,wght` from google/fonts `ofl/archivo` at the same commit | SIL OFL 1.1, copyright 2020 The Archivo Project Authors | https://github.com/google/fonts/tree/main/ofl/archivo , https://github.com/Omnibus-Type/Archivo |

Both cover the Turkish letters (checked by `test/font_glyph_test.dart`). Files are used unmodified. Update by replacing the files and the revision above.
