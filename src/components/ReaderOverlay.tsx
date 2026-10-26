import Slider from '@react-native-community/slider';
import { useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { colors } from '@/lib/theme';
import { READING_MODES, type ReadingMode } from '@/lib/types';

interface Props {
  visible: boolean;
  title: string;
  page: number;
  pageCount: number;
  mode: ReadingMode;
  onBack: () => void;
  onSeek: (page: number) => void;
  onModeChange: (mode: ReadingMode) => void;
}

export function ReaderOverlay({
  visible,
  title,
  page,
  pageCount,
  mode,
  onBack,
  onSeek,
  onModeChange,
}: Props) {
  const insets = useSafeAreaInsets();
  const [scrub, setScrub] = useState<number | null>(null);
  const shown = (scrub ?? page) + 1;

  if (!visible) {
    // Minimal page indicator while reading.
    return (
      <View pointerEvents="none" style={[styles.pill, { bottom: insets.bottom + 6 }]}>
        <Text style={styles.pillText}>
          {page + 1} / {pageCount}
        </Text>
      </View>
    );
  }

  return (
    <>
      <View style={[styles.top, { paddingTop: insets.top + 6 }]}>
        <Pressable onPress={onBack} hitSlop={12} style={styles.back} accessibilityLabel="Back to library">
          <Text style={styles.backText}>‹ Library</Text>
        </Pressable>
        <Text style={styles.title} numberOfLines={1}>
          {title}
        </Text>
        <View style={styles.back} />
      </View>

      <View style={[styles.bottom, { paddingBottom: insets.bottom + 10 }]}>
        <Text style={styles.pageText}>
          Page {shown} of {pageCount}
        </Text>
        {pageCount > 1 && (
          <Slider
            style={styles.slider}
            minimumValue={0}
            maximumValue={pageCount - 1}
            step={1}
            value={page}
            inverted={mode === 'rtl'}
            minimumTrackTintColor={colors.progress}
            maximumTrackTintColor={colors.border}
            thumbTintColor={colors.text}
            onValueChange={(v) => setScrub(Math.round(v))}
            onSlidingComplete={(v) => {
              setScrub(null);
              onSeek(Math.round(v));
            }}
          />
        )}
        <View style={styles.modes}>
          {READING_MODES.map((m) => {
            const selected = m.mode === mode;
            return (
              <Pressable
                key={m.mode}
                onPress={() => onModeChange(m.mode)}
                style={[styles.modeButton, selected && styles.modeSelected]}
                accessibilityRole="button"
                accessibilityState={{ selected }}>
                <Text style={[styles.modeLabel, selected && styles.modeLabelSelected]}>{m.label}</Text>
                <Text style={[styles.modeHint, selected && styles.modeLabelSelected]}>{m.hint}</Text>
              </Pressable>
            );
          })}
        </View>
      </View>
    </>
  );
}

const styles = StyleSheet.create({
  top: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: 12,
    paddingBottom: 10,
    backgroundColor: colors.overlay,
  },
  back: { width: 80 },
  backText: { color: colors.text, fontSize: 17 },
  title: { flex: 1, color: colors.text, fontSize: 15, fontWeight: '600', textAlign: 'center' },
  bottom: {
    position: 'absolute',
    bottom: 0,
    left: 0,
    right: 0,
    paddingHorizontal: 16,
    paddingTop: 12,
    backgroundColor: colors.overlay,
  },
  pageText: { color: colors.textDim, fontSize: 13, textAlign: 'center' },
  slider: { height: 40, marginVertical: 2 },
  modes: { flexDirection: 'row', gap: 8, marginTop: 4 },
  modeButton: {
    flex: 1,
    paddingVertical: 8,
    borderRadius: 10,
    alignItems: 'center',
    backgroundColor: colors.surface,
  },
  modeSelected: { backgroundColor: colors.accent },
  modeLabel: { color: colors.text, fontSize: 13, fontWeight: '600' },
  modeHint: { color: colors.textDim, fontSize: 11, marginTop: 1 },
  modeLabelSelected: { color: colors.bg },
  pill: {
    position: 'absolute',
    alignSelf: 'center',
    paddingHorizontal: 10,
    paddingVertical: 3,
    borderRadius: 10,
    backgroundColor: 'rgba(0,0,0,0.55)',
  },
  pillText: { color: 'rgba(255,255,255,0.85)', fontSize: 11, fontVariant: ['tabular-nums'] },
});
