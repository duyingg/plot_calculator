import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

const manuscriptMaxFile = 8 * 1024 * 1024;
const manuscriptMaxLength = 300000;
const _maxDocumentXml = 16 * 1024 * 1024;

String _decodeText(Uint8List bytes) {
  if (bytes.length >= 2) {
    final big = bytes[0] == 0xfe && bytes[1] == 0xff;
    final little = bytes[0] == 0xff && bytes[1] == 0xfe;
    if (big || little) {
      if (bytes.length.isOdd) throw const FormatException('UTF-16 文本不完整');
      final data = ByteData.sublistView(bytes);
      return String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2)
          data.getUint16(i, little ? Endian.little : Endian.big),
      ]);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw const FormatException('TXT 请保存为 UTF-8 或带 BOM 的 UTF-16 编码');
  }
}

String readManuscript(String filename, Uint8List bytes) {
  if (bytes.length > manuscriptMaxFile) {
    throw const FormatException('文件超过 8 MB，请按章节拆分');
  }
  final name = filename.toLowerCase();
  if (name.endsWith('.txt')) return _checkLength(_decodeText(bytes));
  if (!name.endsWith('.docx')) throw const FormatException('请选择 TXT 或 DOCX');
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final file = archive.findFile('word/document.xml');
    if (file == null || !file.isFile || file.size > _maxDocumentXml) {
      throw const FormatException('DOCX 正文缺失或过大，请按章节拆分');
    }
    final document = XmlDocument.parse(_decodeText(file.content));
    final ns = document.rootElement.namespaceUri;
    if (ns != 'http://schemas.openxmlformats.org/wordprocessingml/2006/main' &&
        ns != 'http://purl.oclc.org/ooxml/wordprocessingml/main') {
      throw const FormatException('DOCX 正文格式无法识别');
    }
    final body = document.rootElement.getElement('body', namespaceUri: ns);
    if (body == null) throw const FormatException('DOCX 没有正文');
    String readParagraph(XmlElement paragraph) {
      final result = StringBuffer();
      void visit(XmlNode node) {
        if (node is XmlElement && node.namespaceUri == ns) {
          switch (node.localName) {
            case 'p':
            case 'del':
            case 'moveFrom':
            case 'txbxContent':
              return;
            case 't':
              result.write(node.innerText);
              return;
            case 'tab':
              result.write('\t');
              return;
            case 'br':
            case 'cr':
              result.write('\u2028');
              return;
          }
        }
        for (final child in node.children) {
          visit(child);
        }
      }

      for (final node in paragraph.children) {
        visit(node);
      }
      return result.toString();
    }

    Iterable<String> paragraphs(XmlElement container) sync* {
      for (final child in container.childElements) {
        if (child.namespaceUri == ns) {
          switch (child.localName) {
            case 'del':
            case 'moveFrom':
            case 'txbxContent':
              continue;
            case 'p':
              yield readParagraph(child);
              continue;
          }
        }
        yield* paragraphs(child);
      }
    }

    return _checkLength(paragraphs(body).join('\n'));
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('无法读取 DOCX，请检查文件是否完整、未加密');
  }
}

String _checkLength(String text) {
  if (text.length > manuscriptMaxLength) {
    throw const FormatException('正文过长，请分成不超过 30 万字符的章节');
  }
  return text;
}

final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _punctuation = RegExp(r'\p{P}', unicode: true);
final _wordRuns = RegExp(
  r'\p{Script=Han}+|(?:(?!\p{Script=Han})\p{L})+(?:[’\x27](?:(?!\p{Script=Han})\p{L})+)*',
  unicode: true,
);
final _han = RegExp(r'^\p{Script=Han}', unicode: true);
final _endSentence = RegExp(
  r'[。！？!?]+[”’」』》）]*|(?<![\d.])\.(?!\.)|(?<!\.)\.(?![\d.])',
);
final _speech = RegExp(
  r'“[^“”]+”|‘[^‘’]+’|「[^「」]+」|『[^『』]+』|"[^"\n]+"|^\s*[—–]{1,2}[^\n]+',
  multiLine: true,
);
const _stopWords = {
  '的',
  '了',
  '在',
  '是',
  '和',
  '也',
  '都',
  '就',
  '着',
  '过',
  '把',
  '被',
  '与',
  '而',
  '又',
  '还',
  '却',
  '但',
  '及',
  '这',
  '那',
  '我',
  '你',
  '他',
  '她',
  '它',
  '我们',
  '你们',
  '他们',
  '她们',
  '它们',
  '一个',
  '一些',
  'the',
  'a',
  'an',
  'and',
  'of',
  'to',
  'in',
  'i',
  'it',
  'is',
};

class _Dictionary {
  final weights = <String, double>{};
  int longest = 1;
  late final double unknown;

  _Dictionary(String source) {
    var total = 0;
    final frequencies = <String, int>{};
    for (final line in const LineSplitter().convert(source)) {
      final columns = line.split(' ');
      if (columns.length < 2) continue;
      final freq = int.tryParse(columns[1]);
      if (freq == null || freq < 1) continue;
      frequencies[columns[0]] = freq;
      total += freq;
      longest = math.max(longest, columns[0].runes.length);
    }
    final scale = math.log(math.max(2, total));
    unknown = -scale;
    for (final entry in frequencies.entries) {
      weights[entry.key] = math.log(entry.value) - scale;
    }
  }

  Iterable<String> split(String text) sync* {
    final chars = text.runes.map(String.fromCharCode).toList();
    final scores = List<double>.filled(chars.length + 1, 0);
    final lengths = List<int>.filled(chars.length, 1);
    for (var i = chars.length - 1; i >= 0; i--) {
      var word = chars[i];
      scores[i] = (weights[word] ?? unknown) + scores[i + 1];
      for (var j = i + 1; j < chars.length && j < i + longest; j++) {
        word += chars[j];
        final weight = weights[word];
        if (weight != null && weight + scores[j + 1] >= scores[i]) {
          scores[i] = weight + scores[j + 1];
          lengths[i] = j + 1 - i;
        }
      }
    }
    for (var i = 0; i < chars.length; i += lengths[i]) {
      yield chars.getRange(i, i + lengths[i]).join();
    }
  }
}

typedef SentenceExample = ({int paragraph, int length, String excerpt});

class ManuscriptReport {
  final int characters, punctuation, paragraphs, words, dialogue, dialogueChars;
  final int short, medium, long;
  final List<MapEntry<String, int>> top;
  final List<SentenceExample> longest;
  const ManuscriptReport({
    required this.characters,
    required this.punctuation,
    required this.paragraphs,
    required this.words,
    required this.dialogue,
    required this.dialogueChars,
    required this.short,
    required this.medium,
    required this.long,
    required this.top,
    required this.longest,
  });
  double get paragraphDensity => paragraphs * 1000 / characters;
  double get dialogueRatio => dialogueChars / characters;
  double get repeatRatio => top.isEmpty ? 0 : top.first.value / words;
  int get sentences => short + medium + long;
}

ManuscriptReport analyzeManuscript((String, String) request) {
  final text = _checkLength(request.$1)
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final characters = _wordChar.allMatches(text).length;
  if (characters == 0) throw const FormatException('请输入含文字或数字的正文');
  final dictionary = _Dictionary(request.$2);
  final counts = <String, int>{};
  var words = 0;
  for (final m in _wordRuns.allMatches(text)) {
    final run = m[0]!;
    final tokens = _han.hasMatch(run)
        ? dictionary.split(run)
        : [run.toLowerCase()];
    for (final word in tokens) {
      if (_stopWords.contains(word)) continue;
      words++;
      counts.update(word, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final ordered = counts.entries.toList()
    ..sort(
      (a, b) => a.value == b.value
          ? a.key.compareTo(b.key)
          : b.value.compareTo(a.value),
    );
  var short = 0, medium = 0, long = 0, dialogue = 0, dialogueChars = 0;
  var paragraphs = 0;
  final longest = <SentenceExample>[];
  void countSentence(String sentence) {
    final length = _wordChar.allMatches(sentence).length;
    if (length == 0) return;
    if (length <= 15) {
      short++;
    } else if (length <= 35) {
      medium++;
    } else {
      long++;
      final index = longest.indexWhere((example) => example.length < length);
      if (index < 0 && longest.length == 3) return;
      final preview = sentence.trim().replaceAll(RegExp(r'\s+'), ' ');
      final runes = preview.runes.take(97).toList();
      final excerpt = runes.length > 96
          ? '${String.fromCharCodes(runes.take(96))}…'
          : preview;
      longest.insert(index < 0 ? longest.length : index, (
        paragraph: paragraphs,
        length: length,
        excerpt: excerpt,
      ));
      if (longest.length > 3) longest.removeLast();
    }
  }

  for (final paragraph in text.split('\n')) {
    if (paragraph.trim().isEmpty) continue;
    paragraphs++;
    var start = 0;
    for (final end in _endSentence.allMatches(paragraph)) {
      countSentence(paragraph.substring(start, end.end));
      start = end.end;
    }
    countSentence(paragraph.substring(start));
  }
  for (final match in _speech.allMatches(text)) {
    final length = _wordChar.allMatches(match[0]!).length;
    if (length == 0) continue;
    dialogue++;
    dialogueChars += length;
  }
  return ManuscriptReport(
    characters: characters,
    punctuation: _punctuation.allMatches(text).length,
    paragraphs: paragraphs,
    words: words,
    dialogue: dialogue,
    dialogueChars: dialogueChars,
    short: short,
    medium: medium,
    long: long,
    top: ordered.take(10).toList(),
    longest: longest,
  );
}
