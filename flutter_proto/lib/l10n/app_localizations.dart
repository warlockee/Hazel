import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @cancel.
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get save;

  /// No description provided for @nameServerTitle.
  ///
  /// In zh, this message translates to:
  /// **'给这台服务器起个名字'**
  String get nameServerTitle;

  /// No description provided for @nameServerHelp.
  ///
  /// In zh, this message translates to:
  /// **'只在这台设备上显示；留空就显示地址'**
  String get nameServerHelp;

  /// No description provided for @removeServerBody.
  ///
  /// In zh, this message translates to:
  /// **'这台设备在它上面的连接、收藏和观看记录都会删掉。以后要再连，得重新输入连接码。'**
  String get removeServerBody;

  /// No description provided for @signOutAndRemove.
  ///
  /// In zh, this message translates to:
  /// **'退出并移除'**
  String get signOutAndRemove;

  /// No description provided for @tabServers.
  ///
  /// In zh, this message translates to:
  /// **'远端'**
  String get tabServers;

  /// No description provided for @settings.
  ///
  /// In zh, this message translates to:
  /// **'设置'**
  String get settings;

  /// No description provided for @serversEmpty.
  ///
  /// In zh, this message translates to:
  /// **'还没有连过服务器。点管理员发来的邀请链接会自动连上，也可以手动添加。'**
  String get serversEmpty;

  /// No description provided for @serversPick.
  ///
  /// In zh, this message translates to:
  /// **'选一台服务器进去。每台服务器有自己的连接码，由那台服务器的管理员发给你。'**
  String get serversPick;

  /// No description provided for @needCodeAgain.
  ///
  /// In zh, this message translates to:
  /// **'要重新输入连接码'**
  String get needCodeAgain;

  /// No description provided for @admin.
  ///
  /// In zh, this message translates to:
  /// **'管理员'**
  String get admin;

  /// No description provided for @rename.
  ///
  /// In zh, this message translates to:
  /// **'起名字'**
  String get rename;

  /// No description provided for @addServer.
  ///
  /// In zh, this message translates to:
  /// **'添加服务器'**
  String get addServer;

  /// No description provided for @video.
  ///
  /// In zh, this message translates to:
  /// **'视频'**
  String get video;

  /// No description provided for @allFiles.
  ///
  /// In zh, this message translates to:
  /// **'所有文件'**
  String get allFiles;

  /// No description provided for @pickerFailed.
  ///
  /// In zh, this message translates to:
  /// **'打不开文件选择器'**
  String get pickerFailed;

  /// No description provided for @openFileOrUrl.
  ///
  /// In zh, this message translates to:
  /// **'打开文件或网址'**
  String get openFileOrUrl;

  /// No description provided for @urlHint.
  ///
  /// In zh, this message translates to:
  /// **'视频网址，或者别人分享的链接'**
  String get urlHint;

  /// No description provided for @chooseLocalFile.
  ///
  /// In zh, this message translates to:
  /// **'选择本机文件…'**
  String get chooseLocalFile;

  /// No description provided for @play.
  ///
  /// In zh, this message translates to:
  /// **'播放'**
  String get play;

  /// No description provided for @urlMustHttp.
  ///
  /// In zh, this message translates to:
  /// **'网址要以 http:// 或 https:// 开头'**
  String get urlMustHttp;

  /// No description provided for @libraryEmpty.
  ///
  /// In zh, this message translates to:
  /// **'片库里还没有视频'**
  String get libraryEmpty;

  /// No description provided for @retry.
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get retry;

  /// No description provided for @switchToAnother.
  ///
  /// In zh, this message translates to:
  /// **'换一台服务器'**
  String get switchToAnother;

  /// No description provided for @library.
  ///
  /// In zh, this message translates to:
  /// **'片库'**
  String get library;

  /// No description provided for @currentServer.
  ///
  /// In zh, this message translates to:
  /// **'正在这台上'**
  String get currentServer;

  /// No description provided for @tapToSwitch.
  ///
  /// In zh, this message translates to:
  /// **'点一下换过去'**
  String get tapToSwitch;

  /// No description provided for @serverList.
  ///
  /// In zh, this message translates to:
  /// **'服务器列表'**
  String get serverList;

  /// No description provided for @serverListSub.
  ///
  /// In zh, this message translates to:
  /// **'添加、改名、退出某台服务器'**
  String get serverListSub;

  /// No description provided for @errTimeout.
  ///
  /// In zh, this message translates to:
  /// **'连接服务器超时'**
  String get errTimeout;

  /// No description provided for @errOffline.
  ///
  /// In zh, this message translates to:
  /// **'连不上服务器，请检查网络'**
  String get errOffline;

  /// No description provided for @errCodeExpired.
  ///
  /// In zh, this message translates to:
  /// **'这台设备的连接码已失效，请重新输入'**
  String get errCodeExpired;

  /// No description provided for @errTooMany.
  ///
  /// In zh, this message translates to:
  /// **'输错太多次了，请稍后再试'**
  String get errTooMany;

  /// No description provided for @errBadResponse.
  ///
  /// In zh, this message translates to:
  /// **'服务器返回异常'**
  String get errBadResponse;

  /// No description provided for @errNeedAdmin.
  ///
  /// In zh, this message translates to:
  /// **'需要管理员权限'**
  String get errNeedAdmin;

  /// No description provided for @errFailed.
  ///
  /// In zh, this message translates to:
  /// **'操作失败'**
  String get errFailed;

  /// No description provided for @errNoUrl.
  ///
  /// In zh, this message translates to:
  /// **'没有拿到播放地址'**
  String get errNoUrl;

  /// No description provided for @updBadPackage.
  ///
  /// In zh, this message translates to:
  /// **'安装包校验不通过，请重试'**
  String get updBadPackage;

  /// No description provided for @updNeedPermission.
  ///
  /// In zh, this message translates to:
  /// **'需要允许「安装未知应用」：点下面的按钮去打开，再回来点安装。'**
  String get updNeedPermission;

  /// No description provided for @later.
  ///
  /// In zh, this message translates to:
  /// **'以后再说'**
  String get later;

  /// No description provided for @openSettings.
  ///
  /// In zh, this message translates to:
  /// **'去设置'**
  String get openSettings;

  /// No description provided for @install.
  ///
  /// In zh, this message translates to:
  /// **'安装'**
  String get install;

  /// No description provided for @update.
  ///
  /// In zh, this message translates to:
  /// **'更新'**
  String get update;

  /// No description provided for @localVideos.
  ///
  /// In zh, this message translates to:
  /// **'本机视频'**
  String get localVideos;

  /// No description provided for @localPermTitle.
  ///
  /// In zh, this message translates to:
  /// **'从这台设备上的视频看起'**
  String get localPermTitle;

  /// No description provided for @localStart.
  ///
  /// In zh, this message translates to:
  /// **'打开一个视频，就开始看'**
  String get localStart;

  /// No description provided for @serversEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'还没有连上片库'**
  String get serversEmptyTitle;

  /// No description provided for @pickServerFirst.
  ///
  /// In zh, this message translates to:
  /// **'先选一座片库'**
  String get pickServerFirst;

  /// No description provided for @localPermBody.
  ///
  /// In zh, this message translates to:
  /// **'允许 Hazel 读取这台设备上的视频后，它们会列在这里。\n视频只在这台设备上播放，不会上传到任何地方。\n不允许也可以用「打开文件或网址」单独选一个来播。'**
  String get localPermBody;

  /// No description provided for @allowVideos.
  ///
  /// In zh, this message translates to:
  /// **'允许读取视频'**
  String get allowVideos;

  /// No description provided for @localEmpty.
  ///
  /// In zh, this message translates to:
  /// **'这台设备上还没有视频。'**
  String get localEmpty;

  /// No description provided for @localPartial.
  ///
  /// In zh, this message translates to:
  /// **'只列出了你选给 Hazel 的视频'**
  String get localPartial;

  /// No description provided for @localPhotosOff.
  ///
  /// In zh, this message translates to:
  /// **'「照片」里的视频还没列出来'**
  String get localPhotosOff;

  /// No description provided for @filesHint.
  ///
  /// In zh, this message translates to:
  /// **'「照片」里的视频在本机页直接就有。别的视频放进「文件」App 的 Hazel 文件夹，也会列在那里。\n选文件时点左上角的 ‹，能看到其他文件夹。'**
  String get filesHint;

  /// No description provided for @localPickMore.
  ///
  /// In zh, this message translates to:
  /// **'再选几部'**
  String get localPickMore;

  /// No description provided for @cloudFetching.
  ///
  /// In zh, this message translates to:
  /// **'这部存在 iCloud，正在下载，下完就放'**
  String get cloudFetching;

  /// No description provided for @openVideoFile.
  ///
  /// In zh, this message translates to:
  /// **'打开视频文件…'**
  String get openVideoFile;

  /// No description provided for @openWithDesktop.
  ///
  /// In zh, this message translates to:
  /// **'也可以在文件上点右键，用 Hazel 打开'**
  String get openWithDesktop;

  /// No description provided for @openWithMobile.
  ///
  /// In zh, this message translates to:
  /// **'也可以在「文件」里选 Hazel 打开'**
  String get openWithMobile;

  /// No description provided for @recentlyPlayed.
  ///
  /// In zh, this message translates to:
  /// **'最近播放'**
  String get recentlyPlayed;

  /// No description provided for @search.
  ///
  /// In zh, this message translates to:
  /// **'搜索'**
  String get search;

  /// No description provided for @tabMe.
  ///
  /// In zh, this message translates to:
  /// **'我的'**
  String get tabMe;

  /// No description provided for @outsideSearch.
  ///
  /// In zh, this message translates to:
  /// **'搜的是服务器上的片子。\n先在「远端」选一台服务器进去。'**
  String get outsideSearch;

  /// No description provided for @outsideMe.
  ///
  /// In zh, this message translates to:
  /// **'收藏和观看历史是跟着服务器存的。\n先在「远端」选一台服务器进去。'**
  String get outsideMe;

  /// No description provided for @goToServers.
  ///
  /// In zh, this message translates to:
  /// **'去「远端」'**
  String get goToServers;

  /// No description provided for @enterServerFirst.
  ///
  /// In zh, this message translates to:
  /// **'先填写服务器地址（点上面的「填写」）'**
  String get enterServerFirst;

  /// No description provided for @codeFormat.
  ///
  /// In zh, this message translates to:
  /// **'连接码是 12 位字母和数字'**
  String get codeFormat;

  /// No description provided for @clipboardEmpty.
  ///
  /// In zh, this message translates to:
  /// **'剪贴板里没有邀请链接或连接码'**
  String get clipboardEmpty;

  /// No description provided for @serverAddress.
  ///
  /// In zh, this message translates to:
  /// **'服务器地址'**
  String get serverAddress;

  /// No description provided for @serverAddrHint.
  ///
  /// In zh, this message translates to:
  /// **'例如 http://192.168.1.10:17680'**
  String get serverAddrHint;

  /// No description provided for @serverAddrHelp.
  ///
  /// In zh, this message translates to:
  /// **'自己架的服务器：地址在服务器的设置页上'**
  String get serverAddrHelp;

  /// No description provided for @ok.
  ///
  /// In zh, this message translates to:
  /// **'好'**
  String get ok;

  /// No description provided for @addrMustHttp.
  ///
  /// In zh, this message translates to:
  /// **'地址不对：要以 http:// 或 https:// 开头'**
  String get addrMustHttp;

  /// No description provided for @loginIntro.
  ///
  /// In zh, this message translates to:
  /// **'点管理员发来的邀请链接会自动连上；也可以粘贴邀请链接，或手动输入连接码。'**
  String get loginIntro;

  /// No description provided for @noServerYet.
  ///
  /// In zh, this message translates to:
  /// **'还没有填写服务器'**
  String get noServerYet;

  /// No description provided for @change.
  ///
  /// In zh, this message translates to:
  /// **'更改'**
  String get change;

  /// No description provided for @fillIn.
  ///
  /// In zh, this message translates to:
  /// **'填写'**
  String get fillIn;

  /// No description provided for @accessCode.
  ///
  /// In zh, this message translates to:
  /// **'连接码'**
  String get accessCode;

  /// No description provided for @pasteInvite.
  ///
  /// In zh, this message translates to:
  /// **'粘贴邀请链接'**
  String get pasteInvite;

  /// No description provided for @connecting.
  ///
  /// In zh, this message translates to:
  /// **'连接中…'**
  String get connecting;

  /// No description provided for @connect.
  ///
  /// In zh, this message translates to:
  /// **'连接'**
  String get connect;

  /// No description provided for @skipToLocal.
  ///
  /// In zh, this message translates to:
  /// **'先不连，看本机的视频'**
  String get skipToLocal;

  /// No description provided for @backAgain.
  ///
  /// In zh, this message translates to:
  /// **'再按一次返回键退出'**
  String get backAgain;

  /// No description provided for @tabLocal.
  ///
  /// In zh, this message translates to:
  /// **'本机'**
  String get tabLocal;

  /// No description provided for @updBadFile.
  ///
  /// In zh, this message translates to:
  /// **'下载的文件校验不对，请重试'**
  String get updBadFile;

  /// No description provided for @updUnzipFailed.
  ///
  /// In zh, this message translates to:
  /// **'解压失败'**
  String get updUnzipFailed;

  /// No description provided for @updNoApp.
  ///
  /// In zh, this message translates to:
  /// **'安装包里没有应用'**
  String get updNoApp;

  /// No description provided for @updNoPath.
  ///
  /// In zh, this message translates to:
  /// **'找不到当前应用的位置'**
  String get updNoPath;

  /// No description provided for @updFound.
  ///
  /// In zh, this message translates to:
  /// **'发现新版本'**
  String get updFound;

  /// No description provided for @updInstalling.
  ///
  /// In zh, this message translates to:
  /// **'正在安装，应用会自动重新打开…'**
  String get updInstalling;

  /// No description provided for @updateNow.
  ///
  /// In zh, this message translates to:
  /// **'立即更新'**
  String get updateNow;

  /// No description provided for @collapseQ.
  ///
  /// In zh, this message translates to:
  /// **'收起（Q）'**
  String get collapseQ;

  /// No description provided for @searchHint.
  ///
  /// In zh, this message translates to:
  /// **'搜索片名或分类'**
  String get searchHint;

  /// No description provided for @all.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get all;

  /// No description provided for @notFound.
  ///
  /// In zh, this message translates to:
  /// **'没有找到'**
  String get notFound;

  /// No description provided for @nowPlaying.
  ///
  /// In zh, this message translates to:
  /// **'正在播放'**
  String get nowPlaying;

  /// No description provided for @removeFromQueue.
  ///
  /// In zh, this message translates to:
  /// **'移出待播'**
  String get removeFromQueue;

  /// No description provided for @addToQueue.
  ///
  /// In zh, this message translates to:
  /// **'加入待播'**
  String get addToQueue;

  /// No description provided for @removedFromQueue.
  ///
  /// In zh, this message translates to:
  /// **'已移出待播'**
  String get removedFromQueue;

  /// No description provided for @queueEmpty.
  ///
  /// In zh, this message translates to:
  /// **'待播队列是空的\n在片库里点影片右边的 ⊕ 加进来'**
  String get queueEmpty;

  /// No description provided for @tapAgainClear.
  ///
  /// In zh, this message translates to:
  /// **'再点一次清空'**
  String get tapAgainClear;

  /// No description provided for @clear.
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get clear;

  /// No description provided for @langAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动识别'**
  String get langAuto;

  /// No description provided for @langJa.
  ///
  /// In zh, this message translates to:
  /// **'日语'**
  String get langJa;

  /// No description provided for @langEs.
  ///
  /// In zh, this message translates to:
  /// **'西班牙语'**
  String get langEs;

  /// No description provided for @langEn.
  ///
  /// In zh, this message translates to:
  /// **'英语'**
  String get langEn;

  /// No description provided for @langKo.
  ///
  /// In zh, this message translates to:
  /// **'韩语'**
  String get langKo;

  /// No description provided for @langFr.
  ///
  /// In zh, this message translates to:
  /// **'法语'**
  String get langFr;

  /// No description provided for @langDe.
  ///
  /// In zh, this message translates to:
  /// **'德语'**
  String get langDe;

  /// No description provided for @langRu.
  ///
  /// In zh, this message translates to:
  /// **'俄语'**
  String get langRu;

  /// No description provided for @langPt.
  ///
  /// In zh, this message translates to:
  /// **'葡萄牙语'**
  String get langPt;

  /// No description provided for @langIt.
  ///
  /// In zh, this message translates to:
  /// **'意大利语'**
  String get langIt;

  /// No description provided for @stageQueued.
  ///
  /// In zh, this message translates to:
  /// **'排队中'**
  String get stageQueued;

  /// No description provided for @stageExtract.
  ///
  /// In zh, this message translates to:
  /// **'提取音频'**
  String get stageExtract;

  /// No description provided for @stageTranscribe.
  ///
  /// In zh, this message translates to:
  /// **'识别语音'**
  String get stageTranscribe;

  /// No description provided for @stageTranslate.
  ///
  /// In zh, this message translates to:
  /// **'翻译成中文'**
  String get stageTranslate;

  /// No description provided for @subNoSpeech.
  ///
  /// In zh, this message translates to:
  /// **'没有识别到对白（可能整段都是音乐或无人声）'**
  String get subNoSpeech;

  /// No description provided for @subReady.
  ///
  /// In zh, this message translates to:
  /// **'字幕已生成'**
  String get subReady;

  /// No description provided for @subCancel.
  ///
  /// In zh, this message translates to:
  /// **'取消生成'**
  String get subCancel;

  /// No description provided for @off.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get off;

  /// No description provided for @subChinese.
  ///
  /// In zh, this message translates to:
  /// **'中文'**
  String get subChinese;

  /// No description provided for @subOriginal.
  ///
  /// In zh, this message translates to:
  /// **'原文'**
  String get subOriginal;

  /// No description provided for @subBoth.
  ///
  /// In zh, this message translates to:
  /// **'双语'**
  String get subBoth;

  /// No description provided for @subRegenEllipsis.
  ///
  /// In zh, this message translates to:
  /// **'重新生成…'**
  String get subRegenEllipsis;

  /// No description provided for @subDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除字幕'**
  String get subDelete;

  /// No description provided for @subUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'这部视频还没有字幕，服务器也暂时不能自动生成。'**
  String get subUnavailable;

  /// No description provided for @subSrtTip.
  ///
  /// In zh, this message translates to:
  /// **'也可以把同名的 .srt 字幕文件（如「片名.zh.srt」）放在视频旁边，会自动加载。'**
  String get subSrtTip;

  /// No description provided for @subWhichLang.
  ///
  /// In zh, this message translates to:
  /// **'视频说的是什么语言？'**
  String get subWhichLang;

  /// No description provided for @subLangTip.
  ///
  /// In zh, this message translates to:
  /// **'开头是音乐或没人说话时自动识别可能判错，已知语言时建议直接选。'**
  String get subLangTip;

  /// No description provided for @back.
  ///
  /// In zh, this message translates to:
  /// **'返回'**
  String get back;

  /// No description provided for @subRegen.
  ///
  /// In zh, this message translates to:
  /// **'重新生成'**
  String get subRegen;

  /// No description provided for @subGenerate.
  ///
  /// In zh, this message translates to:
  /// **'生成字幕'**
  String get subGenerate;

  /// No description provided for @subtitles.
  ///
  /// In zh, this message translates to:
  /// **'字幕'**
  String get subtitles;

  /// No description provided for @disconnectTitle.
  ///
  /// In zh, this message translates to:
  /// **'断开连接？'**
  String get disconnectTitle;

  /// No description provided for @disconnectBody.
  ///
  /// In zh, this message translates to:
  /// **'断开后要重新输入这台服务器的连接码。收藏和观看记录保留在本机。只是想换一台服务器的话，用「换服务器」就行，不用断开。'**
  String get disconnectBody;

  /// No description provided for @disconnect.
  ///
  /// In zh, this message translates to:
  /// **'断开'**
  String get disconnect;

  /// No description provided for @thisDevice.
  ///
  /// In zh, this message translates to:
  /// **'这台设备'**
  String get thisDevice;

  /// No description provided for @switchServer.
  ///
  /// In zh, this message translates to:
  /// **'换服务器'**
  String get switchServer;

  /// No description provided for @devices.
  ///
  /// In zh, this message translates to:
  /// **'设备管理'**
  String get devices;

  /// No description provided for @devicesSub.
  ///
  /// In zh, this message translates to:
  /// **'给新设备生成连接码、吊销旧设备'**
  String get devicesSub;

  /// No description provided for @localVideosSub.
  ///
  /// In zh, this message translates to:
  /// **'直接播这台设备上的视频，不经服务器'**
  String get localVideosSub;

  /// No description provided for @clearHistoryTitle.
  ///
  /// In zh, this message translates to:
  /// **'清空观看历史？'**
  String get clearHistoryTitle;

  /// No description provided for @clearHistoryBody.
  ///
  /// In zh, this message translates to:
  /// **'续播位置也会一起清掉。'**
  String get clearHistoryBody;

  /// No description provided for @historyEmpty.
  ///
  /// In zh, this message translates to:
  /// **'还没有看过的视频'**
  String get historyEmpty;

  /// No description provided for @favsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'还没有收藏\n在播放页右侧点「收藏」'**
  String get favsEmpty;

  /// No description provided for @watchHistory.
  ///
  /// In zh, this message translates to:
  /// **'观看历史'**
  String get watchHistory;

  /// No description provided for @myFavorites.
  ///
  /// In zh, this message translates to:
  /// **'我的收藏'**
  String get myFavorites;

  /// No description provided for @watched.
  ///
  /// In zh, this message translates to:
  /// **'已看完'**
  String get watched;

  /// No description provided for @secAppearance.
  ///
  /// In zh, this message translates to:
  /// **'外观'**
  String get secAppearance;

  /// No description provided for @toDay.
  ///
  /// In zh, this message translates to:
  /// **'切换到白天'**
  String get toDay;

  /// No description provided for @toNight.
  ///
  /// In zh, this message translates to:
  /// **'切换到黑夜'**
  String get toNight;

  /// No description provided for @gallery.
  ///
  /// In zh, this message translates to:
  /// **'光阴集'**
  String get gallery;

  /// No description provided for @gallerySub.
  ///
  /// In zh, this message translates to:
  /// **'三十幅画，各有晨光和月夜。点一幅全屏看：左右划换画，上下划换光线。'**
  String get gallerySub;

  /// No description provided for @galleryCredit.
  ///
  /// In zh, this message translates to:
  /// **'AI 辅助创作，取意梵高原作'**
  String get galleryCredit;

  /// No description provided for @gallerySubDesktop.
  ///
  /// In zh, this message translates to:
  /// **'三十幅画，各有晨光和月夜。点一幅全屏看：← → 换画，D 换光线，Esc 退出。'**
  String get gallerySubDesktop;

  /// No description provided for @artStart.
  ///
  /// In zh, this message translates to:
  /// **'全屏赏画'**
  String get artStart;

  /// No description provided for @artPrev.
  ///
  /// In zh, this message translates to:
  /// **'上一幅'**
  String get artPrev;

  /// No description provided for @artNext.
  ///
  /// In zh, this message translates to:
  /// **'下一幅'**
  String get artNext;

  /// No description provided for @artDay.
  ///
  /// In zh, this message translates to:
  /// **'晨光'**
  String get artDay;

  /// No description provided for @artNight.
  ///
  /// In zh, this message translates to:
  /// **'月夜'**
  String get artNight;

  /// No description provided for @artToDay.
  ///
  /// In zh, this message translates to:
  /// **'换成晨光'**
  String get artToDay;

  /// No description provided for @artToNight.
  ///
  /// In zh, this message translates to:
  /// **'换成月夜'**
  String get artToNight;

  /// No description provided for @artFill.
  ///
  /// In zh, this message translates to:
  /// **'铺满全屏（会裁掉一点边）'**
  String get artFill;

  /// No description provided for @artWhole.
  ///
  /// In zh, this message translates to:
  /// **'看整幅'**
  String get artWhole;

  /// No description provided for @artClose.
  ///
  /// In zh, this message translates to:
  /// **'退出赏画'**
  String get artClose;

  /// No description provided for @idleArt.
  ///
  /// In zh, this message translates to:
  /// **'闲时挂画'**
  String get idleArt;

  /// No description provided for @idleArtOff.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get idleArtOff;

  /// No description provided for @idleArtAfter.
  ///
  /// In zh, this message translates to:
  /// **'{n} 分钟没人碰，就挂上一幅'**
  String idleArtAfter(int n);

  /// No description provided for @darkMode.
  ///
  /// In zh, this message translates to:
  /// **'深色外观'**
  String get darkMode;

  /// No description provided for @darkModeSub.
  ///
  /// In zh, this message translates to:
  /// **'播放页始终是深色'**
  String get darkModeSub;

  /// No description provided for @muteOnStart.
  ///
  /// In zh, this message translates to:
  /// **'启动时静音'**
  String get muteOnStart;

  /// No description provided for @muteOnStartOn.
  ///
  /// In zh, this message translates to:
  /// **'每次打开都从静音开始'**
  String get muteOnStartOn;

  /// No description provided for @muteOnStartOff.
  ///
  /// In zh, this message translates to:
  /// **'记住上次的声音开关'**
  String get muteOnStartOff;

  /// No description provided for @showStats.
  ///
  /// In zh, this message translates to:
  /// **'显示播放信息'**
  String get showStats;

  /// No description provided for @showStatsSub.
  ///
  /// In zh, this message translates to:
  /// **'在播放页上显示起播、跳转用了多久，以及解码方式'**
  String get showStatsSub;

  /// No description provided for @secLocalData.
  ///
  /// In zh, this message translates to:
  /// **'本地数据'**
  String get secLocalData;

  /// No description provided for @favsAndHistory.
  ///
  /// In zh, this message translates to:
  /// **'收藏和观看记录'**
  String get favsAndHistory;

  /// No description provided for @clearCache.
  ///
  /// In zh, this message translates to:
  /// **'清理缓存'**
  String get clearCache;

  /// No description provided for @clearCacheSub.
  ///
  /// In zh, this message translates to:
  /// **'清掉封面图片缓存；收藏、历史和登录都保留'**
  String get clearCacheSub;

  /// No description provided for @cacheCleared.
  ///
  /// In zh, this message translates to:
  /// **'缓存已清理'**
  String get cacheCleared;

  /// No description provided for @secManage.
  ///
  /// In zh, this message translates to:
  /// **'管理'**
  String get secManage;

  /// No description provided for @server.
  ///
  /// In zh, this message translates to:
  /// **'服务器'**
  String get server;

  /// No description provided for @changeCode.
  ///
  /// In zh, this message translates to:
  /// **'更换连接码'**
  String get changeCode;

  /// No description provided for @secOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get secOther;

  /// No description provided for @checkUpdates.
  ///
  /// In zh, this message translates to:
  /// **'检查更新'**
  String get checkUpdates;

  /// No description provided for @updCheckFailed.
  ///
  /// In zh, this message translates to:
  /// **'检查更新失败，请检查网络'**
  String get updCheckFailed;

  /// No description provided for @updChecking.
  ///
  /// In zh, this message translates to:
  /// **'正在检查更新，请稍候'**
  String get updChecking;

  /// No description provided for @about.
  ///
  /// In zh, this message translates to:
  /// **'关于'**
  String get about;

  /// No description provided for @android.
  ///
  /// In zh, this message translates to:
  /// **'安卓'**
  String get android;

  /// No description provided for @serverCopied.
  ///
  /// In zh, this message translates to:
  /// **'已复制服务器地址'**
  String get serverCopied;

  /// No description provided for @licenses.
  ///
  /// In zh, this message translates to:
  /// **'开源许可'**
  String get licenses;

  /// No description provided for @licensesLine.
  ///
  /// In zh, this message translates to:
  /// **'播放内核 mpv、FFmpeg（LGPL）和其它用到的开源软件'**
  String get licensesLine;

  /// No description provided for @changeCodeTitle.
  ///
  /// In zh, this message translates to:
  /// **'更换连接码？'**
  String get changeCodeTitle;

  /// No description provided for @changeCodeBody.
  ///
  /// In zh, this message translates to:
  /// **'会断开当前连接，回到输入连接码的页面。收藏和观看记录保留在本机。'**
  String get changeCodeBody;

  /// No description provided for @changeCodeConfirm.
  ///
  /// In zh, this message translates to:
  /// **'断开并重新输入'**
  String get changeCodeConfirm;

  /// No description provided for @localhostWarn.
  ///
  /// In zh, this message translates to:
  /// **'注意：本机是用 localhost 连的，别的设备用这个地址连不上。请在别的设备上手动填服务器的局域网地址。'**
  String get localhostWarn;

  /// No description provided for @inviteKeyWarn.
  ///
  /// In zh, this message translates to:
  /// **'这个链接和码相当于钥匙，只发给要邀请的人。'**
  String get inviteKeyWarn;

  /// No description provided for @codeCopied.
  ///
  /// In zh, this message translates to:
  /// **'已复制连接码'**
  String get codeCopied;

  /// No description provided for @copyCode.
  ///
  /// In zh, this message translates to:
  /// **'复制连接码'**
  String get copyCode;

  /// No description provided for @inviteCopied.
  ///
  /// In zh, this message translates to:
  /// **'已复制邀请链接'**
  String get inviteCopied;

  /// No description provided for @copyInvite.
  ///
  /// In zh, this message translates to:
  /// **'复制邀请链接'**
  String get copyInvite;

  /// No description provided for @inviteNewDevice.
  ///
  /// In zh, this message translates to:
  /// **'邀请新设备'**
  String get inviteNewDevice;

  /// No description provided for @deviceNameHint.
  ///
  /// In zh, this message translates to:
  /// **'设备名，比如「客厅电视」'**
  String get deviceNameHint;

  /// No description provided for @adminSub.
  ///
  /// In zh, this message translates to:
  /// **'可以管理其他设备'**
  String get adminSub;

  /// No description provided for @deviceNameFirst.
  ///
  /// In zh, this message translates to:
  /// **'先给设备起个名字'**
  String get deviceNameFirst;

  /// No description provided for @createInvite.
  ///
  /// In zh, this message translates to:
  /// **'生成邀请'**
  String get createInvite;

  /// No description provided for @inviteCreated.
  ///
  /// In zh, this message translates to:
  /// **'邀请已生成'**
  String get inviteCreated;

  /// No description provided for @inviteDevice.
  ///
  /// In zh, this message translates to:
  /// **'邀请设备'**
  String get inviteDevice;

  /// No description provided for @invite.
  ///
  /// In zh, this message translates to:
  /// **'邀请'**
  String get invite;

  /// No description provided for @tapAgainRevoke.
  ///
  /// In zh, this message translates to:
  /// **'再点一次吊销'**
  String get tapAgainRevoke;

  /// No description provided for @revoke.
  ///
  /// In zh, this message translates to:
  /// **'吊销'**
  String get revoke;

  /// No description provided for @searchHistory.
  ///
  /// In zh, this message translates to:
  /// **'搜索历史'**
  String get searchHistory;

  /// No description provided for @categories.
  ///
  /// In zh, this message translates to:
  /// **'分类'**
  String get categories;

  /// No description provided for @categoriesFailed.
  ///
  /// In zh, this message translates to:
  /// **'分类加载失败，点这里重试'**
  String get categoriesFailed;

  /// No description provided for @newCodeTitle.
  ///
  /// In zh, this message translates to:
  /// **'换一个连接码？'**
  String get newCodeTitle;

  /// No description provided for @newCodeBody.
  ///
  /// In zh, this message translates to:
  /// **'收到一个新的连接码。会断开当前连接，用新的码重新连接。收藏和观看记录保留在本机。'**
  String get newCodeBody;

  /// No description provided for @sidebarTip.
  ///
  /// In zh, this message translates to:
  /// **'侧边栏（Ctrl/⌘+B）'**
  String get sidebarTip;

  /// No description provided for @searchTip.
  ///
  /// In zh, this message translates to:
  /// **'搜索（/）'**
  String get searchTip;

  /// No description provided for @searchPrompt.
  ///
  /// In zh, this message translates to:
  /// **'搜索你感兴趣的'**
  String get searchPrompt;

  /// No description provided for @home.
  ///
  /// In zh, this message translates to:
  /// **'首页'**
  String get home;

  /// No description provided for @connected.
  ///
  /// In zh, this message translates to:
  /// **'已连接'**
  String get connected;

  /// No description provided for @endedDesktop.
  ///
  /// In zh, this message translates to:
  /// **'播放完了 · 按空格重播'**
  String get endedDesktop;

  /// No description provided for @favorited.
  ///
  /// In zh, this message translates to:
  /// **'已收藏'**
  String get favorited;

  /// No description provided for @unfavorited.
  ///
  /// In zh, this message translates to:
  /// **'已取消收藏'**
  String get unfavorited;

  /// No description provided for @favorite.
  ///
  /// In zh, this message translates to:
  /// **'收藏'**
  String get favorite;

  /// No description provided for @mute.
  ///
  /// In zh, this message translates to:
  /// **'静音'**
  String get mute;

  /// No description provided for @unlock.
  ///
  /// In zh, this message translates to:
  /// **'解锁'**
  String get unlock;

  /// No description provided for @prevTip.
  ///
  /// In zh, this message translates to:
  /// **'上一部（PageUp）'**
  String get prevTip;

  /// No description provided for @nextTip.
  ///
  /// In zh, this message translates to:
  /// **'下一部（PageDown）'**
  String get nextTip;

  /// No description provided for @inQueue.
  ///
  /// In zh, this message translates to:
  /// **'已在待播'**
  String get inQueue;

  /// No description provided for @videoUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'视频暂时无法加载'**
  String get videoUnavailable;

  /// No description provided for @netWaiting.
  ///
  /// In zh, this message translates to:
  /// **'网络断了，恢复后自动接着放'**
  String get netWaiting;

  /// No description provided for @pauseTip.
  ///
  /// In zh, this message translates to:
  /// **'暂停（空格）'**
  String get pauseTip;

  /// No description provided for @playTip.
  ///
  /// In zh, this message translates to:
  /// **'播放（空格）'**
  String get playTip;

  /// No description provided for @subtitlesTip.
  ///
  /// In zh, this message translates to:
  /// **'字幕（V）'**
  String get subtitlesTip;

  /// No description provided for @lockTip.
  ///
  /// In zh, this message translates to:
  /// **'锁定（防误触）'**
  String get lockTip;

  /// No description provided for @theaterExitTip.
  ///
  /// In zh, this message translates to:
  /// **'退出影院模式（T）'**
  String get theaterExitTip;

  /// No description provided for @theaterTip.
  ///
  /// In zh, this message translates to:
  /// **'影院模式（T）'**
  String get theaterTip;

  /// No description provided for @fullExitTip.
  ///
  /// In zh, this message translates to:
  /// **'退出全屏（F / Esc）'**
  String get fullExitTip;

  /// No description provided for @fullTip.
  ///
  /// In zh, this message translates to:
  /// **'全屏（F）'**
  String get fullTip;

  /// No description provided for @speed.
  ///
  /// In zh, this message translates to:
  /// **'倍速'**
  String get speed;

  /// No description provided for @normal.
  ///
  /// In zh, this message translates to:
  /// **'正常'**
  String get normal;

  /// No description provided for @unmuteTip.
  ///
  /// In zh, this message translates to:
  /// **'取消静音（M）'**
  String get unmuteTip;

  /// No description provided for @muteTip.
  ///
  /// In zh, this message translates to:
  /// **'静音（M）'**
  String get muteTip;

  /// No description provided for @fileUnplayable.
  ///
  /// In zh, this message translates to:
  /// **'这个文件放不了'**
  String get fileUnplayable;

  /// No description provided for @endedMobile.
  ///
  /// In zh, this message translates to:
  /// **'播放完了，点一下画面重播'**
  String get endedMobile;

  /// No description provided for @lockedToast.
  ///
  /// In zh, this message translates to:
  /// **'操作已锁定 · 点右侧的锁解除'**
  String get lockedToast;

  /// No description provided for @speedLockedToast.
  ///
  /// In zh, this message translates to:
  /// **'已锁定 {v}x 倍速 · 按住再下滑解除'**
  String speedLockedToast(Object v);

  /// No description provided for @releaseToLock.
  ///
  /// In zh, this message translates to:
  /// **'松手锁定 {v}x 倍速'**
  String releaseToLock(Object v);

  /// No description provided for @swipeDownLock.
  ///
  /// In zh, this message translates to:
  /// **'下滑锁定'**
  String get swipeDownLock;

  /// No description provided for @swipeDownUnlock.
  ///
  /// In zh, this message translates to:
  /// **'下滑解除锁定'**
  String get swipeDownUnlock;

  /// No description provided for @releaseToUnlock.
  ///
  /// In zh, this message translates to:
  /// **'松手解除倍速锁定'**
  String get releaseToUnlock;

  /// No description provided for @speedUnlockedToast.
  ///
  /// In zh, this message translates to:
  /// **'已解除倍速锁定'**
  String get speedUnlockedToast;

  /// No description provided for @unmute.
  ///
  /// In zh, this message translates to:
  /// **'打开声音'**
  String get unmute;

  /// No description provided for @lockControls.
  ///
  /// In zh, this message translates to:
  /// **'锁定操作'**
  String get lockControls;

  /// No description provided for @fullScreen.
  ///
  /// In zh, this message translates to:
  /// **'全屏'**
  String get fullScreen;

  /// No description provided for @landscape.
  ///
  /// In zh, this message translates to:
  /// **'横屏'**
  String get landscape;

  /// No description provided for @more.
  ///
  /// In zh, this message translates to:
  /// **'更多'**
  String get more;

  /// No description provided for @abLoop.
  ///
  /// In zh, this message translates to:
  /// **'AB 循环'**
  String get abLoop;

  /// No description provided for @abSetB.
  ///
  /// In zh, this message translates to:
  /// **'设 B 点'**
  String get abSetB;

  /// No description provided for @abClear.
  ///
  /// In zh, this message translates to:
  /// **'取消循环'**
  String get abClear;

  /// No description provided for @abAToast.
  ///
  /// In zh, this message translates to:
  /// **'A 点 {t} · 再点一次设 B 点'**
  String abAToast(Object t);

  /// No description provided for @abOnToast.
  ///
  /// In zh, this message translates to:
  /// **'循环播放 {a} – {b}'**
  String abOnToast(Object a, Object b);

  /// No description provided for @abOffToast.
  ///
  /// In zh, this message translates to:
  /// **'已取消循环'**
  String get abOffToast;

  /// No description provided for @abTooShort.
  ///
  /// In zh, this message translates to:
  /// **'B 点离 A 点太近，换个位置再点'**
  String get abTooShort;

  /// No description provided for @segmented.
  ///
  /// In zh, this message translates to:
  /// **'分段'**
  String get segmented;

  /// No description provided for @originalFile.
  ///
  /// In zh, this message translates to:
  /// **'原文件'**
  String get originalFile;

  /// No description provided for @watchLandscape.
  ///
  /// In zh, this message translates to:
  /// **'⤢ 横屏观看'**
  String get watchLandscape;

  /// No description provided for @backToPortrait.
  ///
  /// In zh, this message translates to:
  /// **'回到竖屏'**
  String get backToPortrait;

  /// No description provided for @previous.
  ///
  /// In zh, this message translates to:
  /// **'上一部'**
  String get previous;

  /// No description provided for @next.
  ///
  /// In zh, this message translates to:
  /// **'下一部'**
  String get next;

  /// No description provided for @hintDoubleTap.
  ///
  /// In zh, this message translates to:
  /// **'双击左 / 右半边：退 / 进 10 秒'**
  String get hintDoubleTap;

  /// No description provided for @hintDrag.
  ///
  /// In zh, this message translates to:
  /// **'按住左右拖：拖得越远跳得越多，松手才跳'**
  String get hintDrag;

  /// No description provided for @hintHold.
  ///
  /// In zh, this message translates to:
  /// **'按住不动：2 倍速；左滑 1.5 倍，右滑 3 倍，下滑锁定'**
  String get hintHold;

  /// No description provided for @hintPinch.
  ///
  /// In zh, this message translates to:
  /// **'双指：放大画面'**
  String get hintPinch;

  /// No description provided for @gotIt.
  ///
  /// In zh, this message translates to:
  /// **'知道了'**
  String get gotIt;

  /// No description provided for @unlockControls.
  ///
  /// In zh, this message translates to:
  /// **'解除锁定'**
  String get unlockControls;

  /// No description provided for @related.
  ///
  /// In zh, this message translates to:
  /// **'相关'**
  String get related;

  /// No description provided for @relatedFilms.
  ///
  /// In zh, this message translates to:
  /// **'相关推荐'**
  String get relatedFilms;

  /// No description provided for @noRelated.
  ///
  /// In zh, this message translates to:
  /// **'没有同类的片子'**
  String get noRelated;

  /// No description provided for @decSoft.
  ///
  /// In zh, this message translates to:
  /// **'软解'**
  String get decSoft;

  /// No description provided for @brandName.
  ///
  /// In zh, this message translates to:
  /// **'Hazel 榛子'**
  String get brandName;

  /// No description provided for @secPlayback.
  ///
  /// In zh, this message translates to:
  /// **'播放'**
  String get secPlayback;

  /// No description provided for @secConnection.
  ///
  /// In zh, this message translates to:
  /// **'连接'**
  String get secConnection;

  /// No description provided for @language.
  ///
  /// In zh, this message translates to:
  /// **'语言'**
  String get language;

  /// No description provided for @langSystem.
  ///
  /// In zh, this message translates to:
  /// **'跟随系统'**
  String get langSystem;

  /// No description provided for @signOutOf.
  ///
  /// In zh, this message translates to:
  /// **'退出 {name}？'**
  String signOutOf(Object name);

  /// No description provided for @queueNextToast.
  ///
  /// In zh, this message translates to:
  /// **'接着播放待播：{title}'**
  String queueNextToast(Object title);

  /// No description provided for @libraryUpdated.
  ///
  /// In zh, this message translates to:
  /// **'{n, plural, other{片库已更新 · 共 {n} 个视频}}'**
  String libraryUpdated(int n);

  /// No description provided for @libraryWithQueue.
  ///
  /// In zh, this message translates to:
  /// **'片库 · 待播 {n}'**
  String libraryWithQueue(int n);

  /// No description provided for @errHttp.
  ///
  /// In zh, this message translates to:
  /// **'服务器返回异常（HTTP {code}）'**
  String errHttp(Object code);

  /// No description provided for @updDownloadHttp.
  ///
  /// In zh, this message translates to:
  /// **'下载失败（HTTP {code}）'**
  String updDownloadHttp(Object code);

  /// No description provided for @updDownloadErr.
  ///
  /// In zh, this message translates to:
  /// **'下载失败：{e}'**
  String updDownloadErr(Object e);

  /// No description provided for @updNewVersion.
  ///
  /// In zh, this message translates to:
  /// **'有新版本 {v}'**
  String updNewVersion(Object v);

  /// No description provided for @updSize.
  ///
  /// In zh, this message translates to:
  /// **'大小 {mb} MB'**
  String updSize(Object mb);

  /// No description provided for @updDownloading.
  ///
  /// In zh, this message translates to:
  /// **'正在下载 {pct}%'**
  String updDownloading(Object pct);

  /// No description provided for @watchedTo.
  ///
  /// In zh, this message translates to:
  /// **'看到 {t}'**
  String watchedTo(Object t);

  /// No description provided for @queueTab.
  ///
  /// In zh, this message translates to:
  /// **'队列'**
  String get queueTab;

  /// No description provided for @totalCount.
  ///
  /// In zh, this message translates to:
  /// **'{n, plural, other{共 {n} 部}}'**
  String totalCount(int n);

  /// No description provided for @addedToQueueNth.
  ///
  /// In zh, this message translates to:
  /// **'已加入待播 · 第 {n} 部'**
  String addedToQueueNth(int n);

  /// No description provided for @queueSummary.
  ///
  /// In zh, this message translates to:
  /// **'{n, plural, other{共 {n} 部，按顺序接着播 · 按住右边 ≡ 拖动排序}}'**
  String queueSummary(int n);

  /// No description provided for @subAhead.
  ///
  /// In zh, this message translates to:
  /// **'（前面还有 {n} 个）'**
  String subAhead(int n);

  /// No description provided for @subDetected.
  ///
  /// In zh, this message translates to:
  /// **'识别语言：{lang} · '**
  String subDetected(Object lang);

  /// No description provided for @subKeepWatching.
  ///
  /// In zh, this message translates to:
  /// **'可以继续观看，完成后自动显示'**
  String get subKeepWatching;

  /// No description provided for @subLines.
  ///
  /// In zh, this message translates to:
  /// **'{n, plural, other{共 {n} 条}}'**
  String subLines(int n);

  /// No description provided for @subOrigOnly.
  ///
  /// In zh, this message translates to:
  /// **'· 仅原文（未翻译）'**
  String get subOrigOnly;

  /// No description provided for @subLastFailed.
  ///
  /// In zh, this message translates to:
  /// **'上次生成失败：{msg}'**
  String subLastFailed(Object msg);

  /// No description provided for @connectedTo.
  ///
  /// In zh, this message translates to:
  /// **'已连接 {name}'**
  String connectedTo(Object name);

  /// No description provided for @dataSummary.
  ///
  /// In zh, this message translates to:
  /// **'{f} 部收藏 · {h} 条观看记录 · 待播 {q} 部'**
  String dataSummary(Object f, Object h, Object q);

  /// No description provided for @currentVersion.
  ///
  /// In zh, this message translates to:
  /// **'当前版本 {v}'**
  String currentVersion(Object v);

  /// No description provided for @upToDate.
  ///
  /// In zh, this message translates to:
  /// **'已经是最新版本（{v}）'**
  String upToDate(Object v);

  /// No description provided for @aboutLine.
  ///
  /// In zh, this message translates to:
  /// **'Hazel 榛子 {platform} 版 {v}'**
  String aboutLine(Object platform, Object v);

  /// No description provided for @inviteHow.
  ///
  /// In zh, this message translates to:
  /// **'邀请「{name}」：用那台手机的相机扫码，或者把链接发给它。'**
  String inviteHow(Object name);

  /// No description provided for @thisDeviceMark.
  ///
  /// In zh, this message translates to:
  /// **'（本机）'**
  String get thisDeviceMark;

  /// No description provided for @codeEnding.
  ///
  /// In zh, this message translates to:
  /// **'连接码尾号 {last4}'**
  String codeEnding(Object last4);

  /// No description provided for @revoked.
  ///
  /// In zh, this message translates to:
  /// **'已吊销「{name}」'**
  String revoked(Object name);

  /// No description provided for @noResultsFor.
  ///
  /// In zh, this message translates to:
  /// **'没有找到「{q}」相关的视频'**
  String noResultsFor(Object q);

  /// No description provided for @searchTitle.
  ///
  /// In zh, this message translates to:
  /// **'搜索：{q}'**
  String searchTitle(Object q);

  /// No description provided for @connectToQ.
  ///
  /// In zh, this message translates to:
  /// **'连接到 {name}？'**
  String connectToQ(Object name);

  /// No description provided for @inviteSwitchBody.
  ///
  /// In zh, this message translates to:
  /// **'收到一个邀请。会从现在连着的 {name} 换到这台服务器；原来那台留在「远端」的列表里，随时可以换回去。'**
  String inviteSwitchBody(Object name);

  /// No description provided for @volumePct.
  ///
  /// In zh, this message translates to:
  /// **'音量 {n}%'**
  String volumePct(int n);

  /// No description provided for @subtitlesIs.
  ///
  /// In zh, this message translates to:
  /// **'字幕：{mode}'**
  String subtitlesIs(Object mode);

  /// No description provided for @speedLockedAt.
  ///
  /// In zh, this message translates to:
  /// **'已锁定 {v}x · 点此解除'**
  String speedLockedAt(Object v);

  /// No description provided for @speedAt.
  ///
  /// In zh, this message translates to:
  /// **'{v}x 倍速'**
  String speedAt(Object v);

  /// No description provided for @secUnit.
  ///
  /// In zh, this message translates to:
  /// **'秒'**
  String get secUnit;

  /// No description provided for @statsLine.
  ///
  /// In zh, this message translates to:
  /// **'起播 {start}（要地址 {api} + 首帧 {first}）\n跳转 {seek}'**
  String statsLine(Object start, Object api, Object first, Object seek);

  /// No description provided for @resetZoom.
  ///
  /// In zh, this message translates to:
  /// **'还原 {z}×'**
  String resetZoom(Object z);

  /// No description provided for @rating.
  ///
  /// In zh, this message translates to:
  /// **'评分 {s}'**
  String rating(Object s);

  /// No description provided for @decHard.
  ///
  /// In zh, this message translates to:
  /// **'硬解 {hw}'**
  String decHard(Object hw);

  /// No description provided for @remoteTitle.
  ///
  /// In zh, this message translates to:
  /// **'远程访问'**
  String get remoteTitle;

  /// No description provided for @remoteReady.
  ///
  /// In zh, this message translates to:
  /// **'已就绪：出门在外可以直接连回这台服务器，不经过任何中转。'**
  String get remoteReady;

  /// No description provided for @remoteHard.
  ///
  /// In zh, this message translates to:
  /// **'已开启，但这台服务器所在的路由器每次连接都换端口：大多数网络下能连，少数网络（对方也这样时）连不上。把服务器接到主路由器下，或在路由器上打开 UPnP，通常能解决。'**
  String get remoteHard;

  /// No description provided for @remoteNoUdp.
  ///
  /// In zh, this message translates to:
  /// **'已开启，但这台服务器发不出 UDP：只能走较慢的 TCP 直连，部分网络下连不上。检查防火墙是否拦了 UDP。'**
  String get remoteNoUdp;

  /// No description provided for @remoteOffline.
  ///
  /// In zh, this message translates to:
  /// **'暂时连不上牵线服务，出门在外的设备现在连不回来；同一局域网里不受影响。会自动重试。'**
  String get remoteOffline;

  /// No description provided for @remoteOff.
  ///
  /// In zh, this message translates to:
  /// **'没有开启。开启后出门在外也能直接连回这台服务器（服务器设置 HAZEL_REMOTE=on，并放行端口）。'**
  String get remoteOff;

  /// No description provided for @remoteMapped.
  ///
  /// In zh, this message translates to:
  /// **'路由器已开好入口'**
  String get remoteMapped;

  /// No description provided for @remoteId.
  ///
  /// In zh, this message translates to:
  /// **'服务器身份 {fp}… · 端口 {port}'**
  String remoteId(Object fp, Object port);

  /// No description provided for @tracks.
  ///
  /// In zh, this message translates to:
  /// **'音轨·字幕'**
  String get tracks;

  /// No description provided for @audioTracks.
  ///
  /// In zh, this message translates to:
  /// **'音轨'**
  String get audioTracks;

  /// No description provided for @embeddedSubs.
  ///
  /// In zh, this message translates to:
  /// **'字幕轨'**
  String get embeddedSubs;

  /// No description provided for @trackOff.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get trackOff;

  /// No description provided for @trackDefault.
  ///
  /// In zh, this message translates to:
  /// **'默认'**
  String get trackDefault;

  /// No description provided for @trackImageSub.
  ///
  /// In zh, this message translates to:
  /// **'图片字幕'**
  String get trackImageSub;

  /// No description provided for @loadSubFile.
  ///
  /// In zh, this message translates to:
  /// **'加载字幕文件…'**
  String get loadSubFile;

  /// No description provided for @subLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'字幕加载失败'**
  String get subLoadFailed;

  /// No description provided for @share.
  ///
  /// In zh, this message translates to:
  /// **'分享'**
  String get share;

  /// No description provided for @shareHow.
  ///
  /// In zh, this message translates to:
  /// **'对方在浏览器里点开就能看，不用装 App。只看得到这一部。'**
  String get shareHow;

  /// No description provided for @shareDays.
  ///
  /// In zh, this message translates to:
  /// **'链接多久有效'**
  String get shareDays;

  /// No description provided for @nDays.
  ///
  /// In zh, this message translates to:
  /// **'{n} 天'**
  String nDays(int n);

  /// No description provided for @shareFrom.
  ///
  /// In zh, this message translates to:
  /// **'从 {time} 开始放'**
  String shareFrom(String time);

  /// No description provided for @shareSend.
  ///
  /// In zh, this message translates to:
  /// **'发送链接'**
  String get shareSend;

  /// No description provided for @shareMake.
  ///
  /// In zh, this message translates to:
  /// **'生成链接'**
  String get shareMake;

  /// No description provided for @shareCopy.
  ///
  /// In zh, this message translates to:
  /// **'复制链接'**
  String get shareCopy;

  /// No description provided for @shareCopied.
  ///
  /// In zh, this message translates to:
  /// **'已复制分享链接'**
  String get shareCopied;

  /// No description provided for @watchTogetherWeb.
  ///
  /// In zh, this message translates to:
  /// **'在网页里一起看'**
  String get watchTogetherWeb;

  /// No description provided for @openBrowserFailed.
  ///
  /// In zh, this message translates to:
  /// **'打不开浏览器'**
  String get openBrowserFailed;

  /// No description provided for @sharedFilm.
  ///
  /// In zh, this message translates to:
  /// **'分享给你的一部片'**
  String get sharedFilm;

  /// No description provided for @shareWhySignal.
  ///
  /// In zh, this message translates to:
  /// **'连不上牵线服务。检查一下网络，再试一次。'**
  String get shareWhySignal;

  /// No description provided for @shareWhyOffline.
  ///
  /// In zh, this message translates to:
  /// **'对方家里的服务器现在不在线，晚点再试。'**
  String get shareWhyOffline;

  /// No description provided for @shareWhyOld.
  ///
  /// In zh, this message translates to:
  /// **'对方的服务器版本太旧，还不能用 App 直接放。请对方更新服务器，或者在浏览器里打开链接。'**
  String get shareWhyOld;

  /// No description provided for @shareWhyExpired.
  ///
  /// In zh, this message translates to:
  /// **'这个分享已经到期，或者被停掉了。请对方再发一次。'**
  String get shareWhyExpired;

  /// No description provided for @shareWhyDenied.
  ///
  /// In zh, this message translates to:
  /// **'链接不完整，或者已经失效。请对方重新复制一次完整的链接。'**
  String get shareWhyDenied;

  /// No description provided for @shareWhyBusy.
  ///
  /// In zh, this message translates to:
  /// **'这条链接现在看的人满了，等一位看完再来。'**
  String get shareWhyBusy;

  /// No description provided for @shareWhySlow.
  ///
  /// In zh, this message translates to:
  /// **'试得太频繁了，过一分钟再来。'**
  String get shareWhySlow;

  /// No description provided for @shareWhyUnreachable.
  ///
  /// In zh, this message translates to:
  /// **'这个网络连不过去。换成手机流量或另一个 Wi‑Fi 再试。'**
  String get shareWhyUnreachable;

  /// No description provided for @shareWhyLost.
  ///
  /// In zh, this message translates to:
  /// **'网络断了一下，请再试一次。'**
  String get shareWhyLost;

  /// No description provided for @shareWhyFull.
  ///
  /// In zh, this message translates to:
  /// **'这条链接打开过的设备已经满了。请对方再发一条给你。'**
  String get shareWhyFull;

  /// No description provided for @shareWhyFullBy.
  ///
  /// In zh, this message translates to:
  /// **'这条链接打开过的设备已经满了。请 {by} 再发一条给你。'**
  String shareWhyFullBy(String by);

  /// No description provided for @shareWhyGone.
  ///
  /// In zh, this message translates to:
  /// **'这部片已经不在对方的片库里了。'**
  String get shareWhyGone;

  /// No description provided for @shareWhyApp.
  ///
  /// In zh, this message translates to:
  /// **'这个版本的 App 放不了分享链接，请在浏览器里打开。'**
  String get shareWhyApp;

  /// No description provided for @shareWhyOther.
  ///
  /// In zh, this message translates to:
  /// **'出错了，请再试一次。'**
  String get shareWhyOther;

  /// No description provided for @delete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get delete;

  /// No description provided for @deleted.
  ///
  /// In zh, this message translates to:
  /// **'已删除'**
  String get deleted;

  /// No description provided for @deleteFailed.
  ///
  /// In zh, this message translates to:
  /// **'删不了这个视频'**
  String get deleteFailed;

  /// No description provided for @deleteOneTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除这个视频？'**
  String get deleteOneTitle;

  /// No description provided for @deleteManyTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除这 {n} 部视频？'**
  String deleteManyTitle(int n);

  /// No description provided for @deleteForever.
  ///
  /// In zh, this message translates to:
  /// **'会从这台设备上彻底删除，找不回来。'**
  String get deleteForever;

  /// No description provided for @deleteToTrash.
  ///
  /// In zh, this message translates to:
  /// **'会移到废纸篓。'**
  String get deleteToTrash;

  /// No description provided for @deleteToBin.
  ///
  /// In zh, this message translates to:
  /// **'会移到回收站。'**
  String get deleteToBin;

  /// No description provided for @selectVideos.
  ///
  /// In zh, this message translates to:
  /// **'选择'**
  String get selectVideos;

  /// No description provided for @selectAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get selectAll;

  /// No description provided for @selectedVideos.
  ///
  /// In zh, this message translates to:
  /// **'已选 {n} 部'**
  String selectedVideos(int n);

  /// No description provided for @renameVideo.
  ///
  /// In zh, this message translates to:
  /// **'重命名'**
  String get renameVideo;

  /// No description provided for @renameBadChars.
  ///
  /// In zh, this message translates to:
  /// **'名字里不能有 \\ / : * ? \" < > |'**
  String get renameBadChars;

  /// No description provided for @renameDot.
  ///
  /// In zh, this message translates to:
  /// **'名字不能用点开头'**
  String get renameDot;

  /// No description provided for @renameTaken.
  ///
  /// In zh, this message translates to:
  /// **'这个文件夹里已经有同名的了'**
  String get renameTaken;

  /// No description provided for @renameFailed.
  ///
  /// In zh, this message translates to:
  /// **'没改成。文件可能已经移走，或者不让修改。'**
  String get renameFailed;

  /// No description provided for @renamePhoto.
  ///
  /// In zh, this message translates to:
  /// **'「照片」里的文件名苹果不让别的 App 改，新名字只在 Hazel 里显示。'**
  String get renamePhoto;

  /// No description provided for @renamePhotoAgain.
  ///
  /// In zh, this message translates to:
  /// **'只在 Hazel 里显示；清空就变回原来的名字。'**
  String get renamePhotoAgain;

  /// No description provided for @removeFromList.
  ///
  /// In zh, this message translates to:
  /// **'从列表中移除'**
  String get removeFromList;

  /// No description provided for @moveToTrash.
  ///
  /// In zh, this message translates to:
  /// **'移到废纸篓'**
  String get moveToTrash;

  /// No description provided for @moveToBin.
  ///
  /// In zh, this message translates to:
  /// **'移到回收站'**
  String get moveToBin;

  /// No description provided for @coverName.
  ///
  /// In zh, this message translates to:
  /// **'榛子'**
  String get coverName;

  /// No description provided for @coverLine.
  ///
  /// In zh, this message translates to:
  /// **'一眨眼，已入戏。'**
  String get coverLine;

  /// No description provided for @coverResume.
  ///
  /// In zh, this message translates to:
  /// **'继续看《{title}》'**
  String coverResume(String title);

  /// No description provided for @coverOpen.
  ///
  /// In zh, this message translates to:
  /// **'收起画，进入本机视频'**
  String get coverOpen;

  /// No description provided for @coverSetting.
  ///
  /// In zh, this message translates to:
  /// **'开场画'**
  String get coverSetting;

  /// No description provided for @coverSettingSub.
  ///
  /// In zh, this message translates to:
  /// **'隔几小时再打开时，先看一整幅画，点一下收起'**
  String get coverSettingSub;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
