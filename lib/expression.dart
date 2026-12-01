import 'dart:math' as math;

const _digits = '0123456789';
const _superscripts = '⁰¹²³⁴⁵⁶⁷⁸⁹';
const _subscripts = '₀₁₂₃₄₅₆₇₈₉';

String indexedSymbol(int index) =>
    'a${index.toString().split('').map((digit) => _subscripts[_digits.indexOf(digit)]).join()}';

String formulaSource(String notation) => notation
    .replaceAll('×', '*')
    .replaceAll('÷', '/')
    .replaceAll('−', '-')
    .replaceAll('！', '!')
    .replaceAll('，', ',')
    .replaceAll('√', 'sqrt')
    .replaceAll('∑', 'sum')
    .replaceAll('∏', 'prod')
    .replaceAll('均值', 'mean')
    .replaceAll('最小值', 'min')
    .replaceAll('最大值', 'max')
    .replaceAll('绝对值', 'abs')
    .replaceAll('ₙ', 'n')
    .replaceAllMapped(
      RegExp(r'[⁰¹²³⁴⁵⁶⁷⁸⁹]+'),
      (m) =>
          '^${m[0]!.split('').map((c) => _digits[_superscripts.indexOf(c)]).join()}',
    )
    .replaceAllMapped(
      RegExp(r'[₀₁₂₃₄₅₆₇₈₉]+'),
      (m) => m[0]!.split('').map((c) => _digits[_subscripts.indexOf(c)]).join(),
    );

String _absoluteBars(String source) {
  final result = StringBuffer();
  final closers = <String>[];
  var at = 0;
  for (final match in RegExp(r'\babs\s*\(|[()]').allMatches(source)) {
    result.write(source.substring(at, match.start));
    final token = match[0]!;
    if (token.startsWith('abs')) {
      result.write('|');
      closers.add('|');
    } else if (token == '(') {
      result.write('(');
      closers.add(')');
    } else {
      result.write(closers.isEmpty ? ')' : closers.removeLast());
    }
    at = match.end;
  }
  result.write(source.substring(at));
  return result.toString();
}

String formulaDisplay(String source) => _absoluteBars(source)
    .replaceAllMapped(
      RegExp(r'\b(sqrt|min|max|sum|prod|mean)(?=\s*\()'),
      (m) => const {
        'sqrt': '√',
        'min': '最小值',
        'max': '最大值',
        'sum': '∑',
        'prod': '∏',
        'mean': '均值',
      }[m[0]]!,
    )
    .replaceAll('*', '×')
    .replaceAll('/', '÷')
    .replaceAll('-', '−')
    .replaceAllMapped(
      RegExp(r'\^(\d+)(?![\d.^])'),
      (m) =>
          m[1]!.split('').map((c) => _superscripts[_digits.indexOf(c)]).join(),
    );

/// Restricted numeric grammar. Never evaluates host language code.
class Expression {
  static const maxLength = 2048, maxDepth = 48, maxInputs = 32;
  static const functions = {'sqrt', 'abs', 'min', 'max'};
  static const _aggregates = {'sum', 'prod', 'mean'};
  final String source;
  final Map<String, double> values;
  final bool syntaxOnly;
  final List<double>? sequence;
  final bool allowManyVariables;
  int _at = 0, _depth = 0;
  Expression(
    this.source,
    this.values, {
    this.syntaxOnly = false,
    this.sequence,
    this.allowManyVariables = false,
  });
  double evaluate() {
    if (sequence?.isEmpty == true) throw const FormatException('请填写至少一项');
    if (source.length > maxLength) throw const FormatException('公式超过 2048 字符');
    if (!allowManyVariables && values.length > maxInputs) {
      throw const FormatException('最多 32 个变量');
    }
    final result = _sum();
    _space();
    if (_at != source.length) throw FormatException('无法识别第 ${_at + 1} 位字符');
    if (!syntaxOnly && !result.isFinite) {
      throw const FormatException('结果溢出或不是有限数值');
    }
    return result;
  }

  void _space() {
    while (_at < source.length && source[_at].trim().isEmpty) {
      _at++;
    }
  }

  bool _eat(String s) {
    _space();
    if (source.startsWith(s, _at)) {
      _at += s.length;
      return true;
    }
    return false;
  }

  double _sum() {
    var v = _product();
    while (true) {
      if (_eat('+')) {
        v += _product();
      } else if (_eat('-')) {
        v -= _product();
      } else {
        return v;
      }
    }
  }

  double _product() {
    var v = _unary();
    while (true) {
      if (_eat('*')) {
        v *= _unary();
      } else if (_eat('/')) {
        final d = _unary();
        if (!syntaxOnly && d == 0) throw const FormatException('不能除以零');
        v = syntaxOnly ? 1 : v / d;
      } else {
        return v;
      }
    }
  }

  double _unary() {
    if (++_depth > maxDepth) throw const FormatException('公式嵌套过深');
    final v = _eat('-')
        ? -_unary()
        : _eat('+')
        ? _unary()
        : _power();
    _depth--;
    return v;
  }

  double _power() {
    var v = _atom();
    if (_eat('!')) {
      if (syntaxOnly) {
        v = 1;
      } else {
        if (!v.isFinite || v < 0 || v > 170 || v != v.truncateToDouble()) {
          throw const FormatException('阶乘需要 0–170 的整数');
        }
        var factorial = 1.0;
        for (var i = 2; i <= v; i++) {
          factorial *= i;
        }
        v = factorial;
      }
    }
    if (!_eat('^')) return v;
    final p = _unary();
    if (!syntaxOnly && v == 0 && p == 0) throw const FormatException('不支持 0^0');
    final r = syntaxOnly ? 1.0 : math.pow(v, p).toDouble();
    if (!r.isFinite) throw const FormatException('幂运算结果无效或溢出');
    return r;
  }

  double _atom() {
    if (_eat('|')) {
      final v = _sum();
      if (!_eat('|')) throw const FormatException('绝对值缺少结束竖线');
      return v.abs();
    }
    if (_eat('(')) {
      final v = _sum();
      if (!_eat(')')) throw const FormatException('缺少右括号');
      return v;
    }
    _space();
    final rest = source.substring(_at);
    final number = RegExp(r'^(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?')
        .firstMatch(rest);
    if (number != null) {
      _at += number[0]!.length;
      final v = double.parse(number[0]!);
      if (!v.isFinite) throw const FormatException('数字超出范围');
      return v;
    }
    final name = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*').firstMatch(rest)?[0];
    if (name == null) throw FormatException('第 ${_at + 1} 位需要数字、变量或括号');
    _at += name.length;
    if (!_eat('(')) {
      final items = sequence;
      if (items != null && name == 'n') return items.length.toDouble();
      if (items != null && name == 'an') return items.last;
      final index = items == null
          ? null
          : int.tryParse(RegExp(r'^a([1-9]\d*)$').firstMatch(name)?[1] ?? '');
      if (items != null && index != null && index <= items.length) {
        return items[index - 1];
      }
      if (!values.containsKey(name)) throw FormatException('变量 $name 未定义或未填写');
      return values[name]!;
    }
    if (!functions.contains(name) && !_aggregates.contains(name)) {
      throw FormatException('不支持函数 $name');
    }
    if (sequence case final items?
        when {'sum', 'prod', 'mean', 'min', 'max'}.contains(name)) {
      final position = _at;
      if (_eat('a') && _eat(')')) {
        return switch (name) {
          'sum' => items.fold(0.0, (a, b) => a + b),
          'prod' => items.fold(1.0, (a, b) => a * b),
          'mean' => items.fold(0.0, (a, b) => a + b / items.length),
          'min' => items.reduce(math.min),
          _ => items.reduce(math.max),
        };
      }
      _at = position;
    }
    final args = <double>[_sum()];
    while (_eat(',')) {
      args.add(_sum());
    }
    if (!_eat(')')) throw const FormatException('函数缺少右括号');
    if ((name == 'sqrt' || name == 'abs') && args.length != 1 ||
        (name == 'min' || name == 'max') && args.length < 2) {
      throw const FormatException('函数参数数量不正确');
    }
    if (syntaxOnly) return 1;
    if (name == 'sqrt') {
      if (args[0] < 0) throw const FormatException('不能对负数开平方');
      return math.sqrt(args[0]);
    }
    if (name == 'abs') return args[0].abs();
    if (name == 'sum') return args.fold(0.0, (a, b) => a + b);
    if (name == 'prod') return args.fold(1.0, (a, b) => a * b);
    if (name == 'mean') return args.fold(0.0, (a, b) => a + b / args.length);
    return args.reduce(name == 'min' ? math.min : math.max);
  }
}
