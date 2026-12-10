import { describe, expect, it } from '@ohos/hypium';
import { activeLineIndex, LyricLine, LyricsDocument, parseLrc } from '../main/ets/model/LyricsModel';
import { parseLyricsDocumentJson, LyricsClient } from '../main/ets/network/LyricsClient';

export default function lyricsModelTest() {
  describe('LyricsModelTest', () => {
    it('parses_multiple_timestamps_metadata_and_sorts_lines', 0, () => {
      const raw = '[ti:Demo Song]\n[ar:Demo Artist]\n[01:02.50][00:15.00]Chorus\n' +
        '[00:12.34]Verse\n[00:00.5]Intro\n';
      const lines = parseLrc(raw);
      expect(lines.length).assertEqual(4);
      expect(lines[0].timeMs).assertEqual(500);
      expect(lines[0].text).assertEqual('Intro');
      expect(lines[1].timeMs).assertEqual(12340);
      expect(lines[1].text).assertEqual('Verse');
      expect(lines[2].timeMs).assertEqual(15000);
      expect(lines[2].text).assertEqual('Chorus');
      expect(lines[3].timeMs).assertEqual(62500);
      expect(lines[3].text).assertEqual('Chorus');
    });

    it('converts_fraction_digits_to_milliseconds', 0, () => {
      const lines = parseLrc('[00:01.5]a\n[00:02.05]b\n[00:03.005]c\n[00:04.1234]d\n[00:05]e');
      expect(lines.length).assertEqual(5);
      expect(lines[0].timeMs).assertEqual(1500);
      expect(lines[1].timeMs).assertEqual(2050);
      expect(lines[2].timeMs).assertEqual(3005);
      expect(lines[3].timeMs).assertEqual(4123);
      expect(lines[4].timeMs).assertEqual(5000);
    });

    it('applies_positive_and_negative_offset_globally', 0, () => {
      const positive = parseLrc('[offset:+250]\n[00:10.00]A\n[00:12.50]B');
      expect(positive.length).assertEqual(2);
      expect(positive[0].timeMs).assertEqual(10250);
      expect(positive[1].timeMs).assertEqual(12750);

      // The offset tag is honored even when it appears after lyric lines.
      const negative = parseLrc('[00:10.00]A\n[offset:-500]\n[00:20.00]B');
      expect(negative.length).assertEqual(2);
      expect(negative[0].timeMs).assertEqual(9500);
      expect(negative[1].timeMs).assertEqual(19500);
    });

    it('handles_crlf_skips_empty_text_and_dedupes', 0, () => {
      const raw = '[00:01.00]First\r\n[00:02.00]Second\r\n[00:03.00]\r\n' +
        '[00:06.00]Hello\r\n[00:06.00]Hello \r\n[00:07.00]World';
      const lines = parseLrc(raw);
      expect(lines.length).assertEqual(4);
      expect(lines[0].text).assertEqual('First');
      expect(lines[1].text).assertEqual('Second');
      expect(lines[2].text).assertEqual('Hello');
      expect(lines[2].timeMs).assertEqual(6000);
      expect(lines[3].text).assertEqual('World');
    });

    it('skips_invalid_and_metadata_tags', 0, () => {
      const raw = '[foo:bar]\n[xx]text\nnot a timestamp [00:01.00]\n[00:xx.00]broken\n[00:02.00]Real';
      const lines = parseLrc(raw);
      expect(lines.length).assertEqual(1);
      expect(lines[0].timeMs).assertEqual(2000);
      expect(lines[0].text).assertEqual('Real');
      expect(parseLrc('').length).assertEqual(0);
      expect(parseLrc('[offset:+100]').length).assertEqual(0);
    });

    it('finds_active_line_at_boundaries', 0, () => {
      const lines = parseLrc('[00:01.00]A\n[00:02.00]B\n[00:02.00]C\n[00:03.00]D');
      expect(lines.length).assertEqual(4);
      expect(activeLineIndex([], 0)).assertEqual(-1);
      expect(activeLineIndex(lines, -1)).assertEqual(-1);
      expect(activeLineIndex(lines, 0)).assertEqual(-1);
      expect(activeLineIndex(lines, 999)).assertEqual(-1);
      expect(activeLineIndex(lines, 1000)).assertEqual(0);
      expect(activeLineIndex(lines, 1999)).assertEqual(0);
      expect(activeLineIndex(lines, 2000)).assertEqual(2);
      expect(activeLineIndex(lines, 2999)).assertEqual(2);
      expect(activeLineIndex(lines, 3000)).assertEqual(3);
      expect(activeLineIndex(lines, 999999)).assertEqual(3);
    });

    it('keeps_plain_only_documents_untimed', 0, () => {
      const doc = parseLyricsDocumentJson(
        '{"found":true,"synced":false,"synced_lyrics":"","plain_lyrics":"line one\\nline two","source":"lrclib"}'
      );
      expect(doc !== null).assertTrue();
      expect(doc!.found).assertTrue();
      expect(doc!.synced).assertFalse();
      expect(doc!.lines.length).assertEqual(0);
      expect(doc!.plain).assertEqual('line one\nline two');
      expect(doc!.source).assertEqual('lrclib');
    });

    it('parses_synced_documents_into_timed_lines', 0, () => {
      const doc = parseLyricsDocumentJson(
        '{"found":true,"synced":true,"synced_lyrics":"[00:01.00]A\\n[00:03.00]B",' +
          '"plain_lyrics":"A\\nB","source":"lrclib"}'
      );
      expect(doc !== null).assertTrue();
      expect(doc!.found).assertTrue();
      expect(doc!.synced).assertTrue();
      expect(doc!.lines.length).assertEqual(2);
      expect(doc!.lines[0].timeMs).assertEqual(1000);
      expect(doc!.lines[0].text).assertEqual('A');
      expect(doc!.lines[1].timeMs).assertEqual(3000);

      // Lyrics without an explicit found flag are still surfaced.
      const inferred = parseLyricsDocumentJson('{"synced_lyrics":"[00:01.00]Only"}');
      expect(inferred !== null).assertTrue();
      expect(inferred!.found).assertTrue();
      expect(inferred!.synced).assertTrue();
    });

    it('returns_empty_document_without_a_base_url', 0, async () => {
      // No network is touched: an unconfigured client degrades to an empty document.
      const client = new LyricsClient('', '');
      const doc = await client.fetch('Song', 'Artist', 'Album', 240);
      expect(doc.found).assertFalse();
      expect(doc.synced).assertFalse();
      expect(doc.lines.length).assertEqual(0);
      expect(doc.plain).assertEqual('');
      client.clearCache();
    });

    it('rejects_malformed_documents', 0, () => {
      expect(parseLyricsDocumentJson('not json') === null).assertTrue();
      expect(parseLyricsDocumentJson('') === null).assertTrue();
      expect(parseLyricsDocumentJson('{"found":false}')!.found).assertFalse();
      const empty = new LyricsDocument();
      expect(empty.found).assertFalse();
      expect(empty.synced).assertFalse();
      expect(empty.lines.length).assertEqual(0);
      const line = new LyricLine();
      expect(line.timeMs).assertEqual(0);
      expect(line.text).assertEqual('');
    });
  });
}
