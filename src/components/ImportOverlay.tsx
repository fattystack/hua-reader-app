import { ActivityIndicator, Modal, StyleSheet, Text, View } from 'react-native';

import type { ImportProgress } from '@/lib/importer';
import { colors } from '@/lib/theme';

export function ImportOverlay({ progress }: { progress: ImportProgress | null }) {
  const pct =
    progress && progress.total > 0 ? Math.round((progress.done / progress.total) * 100) : null;
  return (
    <Modal visible={progress != null} transparent animationType="fade">
      <View style={styles.backdrop}>
        <View style={styles.box}>
          <ActivityIndicator color={colors.text} />
          <Text style={styles.heading}>
            Importing{progress && progress.itemCount > 1 ? ` ${progress.item} of ${progress.itemCount}` : ''}
          </Text>
          <Text style={styles.title} numberOfLines={2}>
            {progress?.title ?? ''}
          </Text>
          <View style={styles.track}>
            <View style={[styles.fill, { width: `${pct ?? 0}%` }]} />
          </View>
          <Text style={styles.meta}>
            {progress && progress.total > 0 ? `${progress.done} / ${progress.total} pages` : 'Reading file…'}
          </Text>
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: {
    flex: 1,
    backgroundColor: 'rgba(0,0,0,0.6)',
    alignItems: 'center',
    justifyContent: 'center',
  },
  box: {
    width: 280,
    padding: 20,
    borderRadius: 14,
    backgroundColor: colors.surfaceRaised,
    alignItems: 'center',
    gap: 8,
  },
  heading: { color: colors.text, fontSize: 16, fontWeight: '600', marginTop: 4 },
  title: { color: colors.textDim, fontSize: 13, textAlign: 'center' },
  track: {
    alignSelf: 'stretch',
    height: 4,
    borderRadius: 2,
    backgroundColor: colors.border,
    overflow: 'hidden',
    marginTop: 6,
  },
  fill: { height: 4, backgroundColor: colors.progress },
  meta: { color: colors.textDim, fontSize: 12 },
});
