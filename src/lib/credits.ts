// Attribution shown on the Credits screen. Keep it in sync with CREDITS.md;
// test/credits.test.ts checks it against package.json and node_modules.

export type Inspiration = {
  name: string;
  url: string;
  license: string;
  note: string;
};

export type Dependency = {
  name: string;
  license: string;
  url: string;
};

export const INSPIRATIONS: Inspiration[] = [
  {
    name: 'Mihon',
    url: 'https://github.com/mihonapp/mihon',
    license: 'Apache-2.0',
    note: 'Open-source manga reader for Android.',
  },
  {
    name: 'Komikku',
    url: 'https://github.com/komikku-app/komikku',
    license: 'Apache-2.0',
    note: 'Open-source manga reader for Android, based on Mihon.',
  },
];

export const NO_CODE_STATEMENT =
  "Reader's design and feature set were inspired by Mihon and Komikku. No code from those " +
  'projects is included: Reader is a separate iOS app, written from scratch. It uses none of ' +
  'their source code, assets, names, or logos, and they are not affiliated with it.';

const expo = (pkg: string) => ({
  name: pkg,
  license: 'MIT',
  url: `https://github.com/expo/expo/tree/main/packages/${pkg}`,
});

/** Runtime npm dependencies bundled into the app. */
export const DEPENDENCIES: Dependency[] = [
  expo('expo'),
  expo('expo-constants'),
  expo('expo-document-picker'),
  expo('expo-file-system'),
  expo('expo-font'),
  expo('expo-image'),
  expo('expo-image-manipulator'),
  expo('expo-linking'),
  expo('expo-router'),
  expo('expo-splash-screen'),
  expo('expo-status-bar'),
  expo('expo-system-ui'),
  { name: 'react', license: 'MIT', url: 'https://github.com/facebook/react' },
  { name: 'react-dom', license: 'MIT', url: 'https://github.com/facebook/react' },
  { name: 'react-native', license: 'MIT', url: 'https://github.com/facebook/react-native' },
  {
    name: 'react-native-gesture-handler',
    license: 'MIT',
    url: 'https://github.com/software-mansion/react-native-gesture-handler',
  },
  {
    name: 'react-native-reanimated',
    license: 'MIT',
    url: 'https://github.com/software-mansion/react-native-reanimated',
  },
  {
    name: 'react-native-worklets',
    license: 'MIT',
    url: 'https://github.com/software-mansion/react-native-reanimated',
  },
  {
    name: 'react-native-safe-area-context',
    license: 'MIT',
    url: 'https://github.com/AppAndFlow/react-native-safe-area-context',
  },
  {
    name: 'react-native-screens',
    license: 'MIT',
    url: 'https://github.com/software-mansion/react-native-screens',
  },
  { name: 'react-native-web', license: 'MIT', url: 'https://github.com/necolas/react-native-web' },
  {
    name: '@react-native-async-storage/async-storage',
    license: 'MIT',
    url: 'https://github.com/react-native-async-storage/async-storage',
  },
  {
    name: '@react-native-community/slider',
    license: 'MIT',
    url: 'https://github.com/callstack/react-native-slider',
  },
  { name: 'fflate', license: 'MIT', url: 'https://github.com/101arrowz/fflate' },
];
