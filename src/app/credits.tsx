import * as Linking from 'expo-linking';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';

import { DEPENDENCIES, INSPIRATIONS, NO_CODE_STATEMENT } from '@/lib/credits';
import { colors } from '@/lib/theme';

function open(url: string) {
  void Linking.openURL(url);
}

export default function CreditsScreen() {
  return (
    <ScrollView
      style={styles.screen}
      contentInsetAdjustmentBehavior="automatic"
      contentContainerStyle={styles.content}>
      <Text style={styles.sectionTitle}>Inspired by</Text>
      <View style={styles.card}>
        {INSPIRATIONS.map((p, i) => (
          <Pressable
            key={p.name}
            onPress={() => open(p.url)}
            accessibilityRole="link"
            accessibilityLabel={`${p.name} on GitHub`}
            style={({ pressed }) => [styles.row, i > 0 && styles.rowDivider, pressed && styles.pressed]}>
            <View style={{ flex: 1 }}>
              <Text style={styles.rowTitle}>{p.name}</Text>
              <Text style={styles.rowSub}>{p.note}</Text>
              <Text style={styles.link}>{p.url.replace('https://', '')}</Text>
            </View>
            <Text style={styles.badge}>{p.license}</Text>
          </Pressable>
        ))}
      </View>
      <Text style={styles.body}>{NO_CODE_STATEMENT}</Text>

      <Text style={styles.sectionTitle}>Open-source libraries</Text>
      <View style={styles.card}>
        {DEPENDENCIES.map((d, i) => (
          <Pressable
            key={d.name}
            onPress={() => open(d.url)}
            accessibilityRole="link"
            accessibilityLabel={`${d.name}, ${d.license} license`}
            style={({ pressed }) => [styles.row, i > 0 && styles.rowDivider, pressed && styles.pressed]}>
            <Text style={[styles.rowTitle, styles.mono, { flex: 1 }]} numberOfLines={1}>
              {d.name}
            </Text>
            <Text style={styles.badge}>{d.license}</Text>
          </Pressable>
        ))}
      </View>
      <Text style={styles.footer}>
        Full license texts are included with each package. See CREDITS.md and NOTICE in the source
        code for details.
      </Text>
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: colors.bg },
  content: { padding: 16, paddingBottom: 48 },
  sectionTitle: {
    color: colors.textDim,
    fontSize: 13,
    fontWeight: '600',
    textTransform: 'uppercase',
    letterSpacing: 0.6,
    marginTop: 16,
    marginBottom: 8,
    marginLeft: 4,
  },
  card: {
    backgroundColor: colors.surface,
    borderRadius: 12,
    borderWidth: StyleSheet.hairlineWidth,
    borderColor: colors.border,
    overflow: 'hidden',
  },
  row: { flexDirection: 'row', alignItems: 'center', paddingHorizontal: 14, paddingVertical: 12, gap: 12 },
  rowDivider: { borderTopWidth: StyleSheet.hairlineWidth, borderTopColor: colors.border },
  pressed: { backgroundColor: colors.surfaceRaised },
  rowTitle: { color: colors.text, fontSize: 16, fontWeight: '600' },
  rowSub: { color: colors.textDim, fontSize: 13, marginTop: 2 },
  link: { color: colors.progress, fontSize: 13, marginTop: 4 },
  mono: { fontSize: 14, fontWeight: '500' },
  badge: {
    color: colors.textDim,
    fontSize: 12,
    fontWeight: '600',
    backgroundColor: colors.surfaceRaised,
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: 8,
    overflow: 'hidden',
  },
  body: { color: colors.textDim, fontSize: 14, lineHeight: 20, marginTop: 10, marginHorizontal: 4 },
  footer: { color: colors.textDim, fontSize: 12, lineHeight: 17, marginTop: 14, marginHorizontal: 4 },
});
