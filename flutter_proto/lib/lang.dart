import 'dart:ui';

import 'package:flutter/widgets.dart';

import 'l10n/app_localizations.dart';

/* ── 界面语言：中文系统显示中文，其它一律英文；设置里可以手动定（'' = 跟随系统，'zh'，'en'） ── */
String _pref = '';

Locale get appLocale {
  final code = _pref.isNotEmpty ? _pref : PlatformDispatcher.instance.locale.languageCode;
  return Locale(code == 'zh' ? 'zh' : 'en');
}

bool get isZh => appLocale.languageCode == 'zh';

/// 当前语言的文案。不用 BuildContext，toast、报错这些地方也能用
AppLocalizations get L => lookupAppLocalizations(appLocale);

/// 换语言后把整棵树重画一遍（文案是直接取的，不走 InheritedWidget）
void applyLang(String pref) {
  _pref = pref;
  void visit(Element e) {
    e.markNeedsBuild();
    e.visitChildren(visit);
  }
  WidgetsBinding.instance.rootElement?.visitChildren(visit);
}

set langPref(String v) => _pref = v;
