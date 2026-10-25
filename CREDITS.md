# Credits

## Inspiration

Reader's design and feature set were inspired by two open-source Android manga
readers:

| Project | Repository | License |
| --- | --- | --- |
| Mihon | https://github.com/mihonapp/mihon | Apache License 2.0 |
| Komikku | https://github.com/komikku-app/komikku | Apache License 2.0 |

Both projects are licensed under the Apache License, Version 2.0
(https://www.apache.org/licenses/LICENSE-2.0). Their `LICENSE` files are the
unmodified Apache-2.0 text. Neither repository has a `NOTICE` file (checked
2026-10-25 on Mihon's `main` branch and Komikku's `master` branch). Their READMEs
state these copyright lines:

- Mihon: "Copyright © 2015 Javier Tomás" and "Copyright © 2024 Mihon Open Source Project"
- Komikku: "Copyright 2015 Javier Tomás"

**No code from those projects is included.** Mihon and Komikku are written in
Kotlin for Android. Reader is a separate TypeScript / React Native app for iOS,
written from scratch. We looked at how those apps work and are laid out, and we
use none of their source code, assets, names, or logos. Mihon and Komikku are not
affiliated with Reader and do not endorse it.

## Open-source dependencies

Reader is built on these npm packages. The license for each one was read from
its `package.json` in `node_modules`.

### Runtime

| Package | Version | License |
| --- | --- | --- |
| expo | 58.0.19 | MIT |
| expo-constants | 58.0.13 | MIT |
| expo-document-picker | 58.0.4 | MIT |
| expo-file-system | 58.0.11 | MIT |
| expo-font | 58.0.10 | MIT |
| expo-image | 58.0.17 | MIT |
| expo-image-manipulator | 58.0.15 | MIT |
| expo-linking | 58.0.14 | MIT |
| expo-router | 58.0.26 | MIT |
| expo-splash-screen | 58.0.11 | MIT |
| expo-status-bar | 58.0.4 | MIT |
| expo-system-ui | 58.0.6 | MIT |
| react | 19.3.0 | MIT |
| react-dom | 19.3.0 | MIT |
| react-native | 0.88.0 | MIT |
| react-native-gesture-handler | 3.3.0 | MIT |
| react-native-reanimated | 4.7.1 | MIT |
| react-native-worklets | 0.13.0 | MIT |
| react-native-safe-area-context | 5.10.1 | MIT |
| react-native-screens | 4.30.0 | MIT |
| react-native-web | 0.21.4 | MIT |
| @react-native-async-storage/async-storage | 2.2.0 | MIT |
| @react-native-community/slider | 5.2.1 | MIT |
| fflate | 0.8.3 | MIT |

### Development only (not shipped in the app)

| Package | Version | License |
| --- | --- | --- |
| typescript | 6.0.3 | Apache-2.0 |
| eslint | 9.39.5 | MIT |
| eslint-config-expo | 58.0.4 | MIT |
| tsx | 4.23.15 | MIT |
| @types/node | 22.20.5 | MIT |
| @types/react | 19.3.0 | MIT |

The app's Credits screen (Library → ⓘ) shows the same information. It is kept
in `src/lib/credits.ts`, and `test/credits.test.ts` checks that the list matches
`package.json` and the licenses in `node_modules`.
