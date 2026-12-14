// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get nameServerTitle => 'Name this server';

  @override
  String get nameServerHelp =>
      'Shown only on this device. Leave empty to show the address.';

  @override
  String get removeServerBody =>
      'This device\'s connection, favorites and watch history for this server will be deleted. To connect again you\'ll need to enter the access code.';

  @override
  String get signOutAndRemove => 'Sign out and remove';

  @override
  String get tabServers => 'Servers';

  @override
  String get settings => 'Settings';

  @override
  String get serversEmpty =>
      'No servers yet. Open an invite link from the admin to connect automatically, or add one manually.';

  @override
  String get serversPick =>
      'Choose a server. Each server has its own access code, issued by that server\'s admin.';

  @override
  String get needCodeAgain => 'Access code needed again';

  @override
  String get admin => 'Admin';

  @override
  String get rename => 'Rename';

  @override
  String get addServer => 'Add server';

  @override
  String get video => 'Video';

  @override
  String get allFiles => 'All files';

  @override
  String get pickerFailed => 'Couldn\'t open the file picker';

  @override
  String get openFileOrUrl => 'Open file or URL';

  @override
  String get urlHint => 'Video URL starting with http:// or https://';

  @override
  String get chooseLocalFile => 'Choose a file…';

  @override
  String get play => 'Play';

  @override
  String get urlMustHttp => 'The URL must start with http:// or https://';

  @override
  String get libraryEmpty => 'No videos in the library yet';

  @override
  String get retry => 'Retry';

  @override
  String get switchToAnother => 'Switch server';

  @override
  String get library => 'Library';

  @override
  String get currentServer => 'Current server';

  @override
  String get tapToSwitch => 'Tap to switch';

  @override
  String get serverList => 'Server list';

  @override
  String get serverListSub => 'Add, rename or sign out of servers';

  @override
  String get errTimeout => 'Connection to the server timed out';

  @override
  String get errOffline => 'Can\'t reach the server. Check your network.';

  @override
  String get errCodeExpired =>
      'This device\'s access code is no longer valid. Please enter it again.';

  @override
  String get errTooMany => 'Too many wrong attempts. Try again later.';

  @override
  String get errBadResponse => 'Unexpected response from the server';

  @override
  String get errNeedAdmin => 'Admin permission required';

  @override
  String get errFailed => 'Something went wrong';

  @override
  String get errNoUrl => 'Couldn\'t get a playback URL';

  @override
  String get updBadPackage =>
      'The download failed verification. Please try again.';

  @override
  String get updNeedPermission =>
      'Allow “Install unknown apps” first: tap the button below to turn it on, then come back and tap Install.';

  @override
  String get later => 'Later';

  @override
  String get openSettings => 'Open Settings';

  @override
  String get install => 'Install';

  @override
  String get update => 'Update';

  @override
  String get localVideos => 'Videos on this device';

  @override
  String get localPermBody =>
      'Once you allow Hazel to read the videos on this device, they\'ll be listed here.\nVideos play only on this device and are never uploaded.\nYou can also skip this and pick a single file with “Open file or URL”.';

  @override
  String get allowVideos => 'Allow access to videos';

  @override
  String get localEmpty => 'No videos on this device yet.';

  @override
  String get openVideoFile => 'Open a video file…';

  @override
  String get openWithDesktop =>
      'You can also right-click a file and open it with Hazel';

  @override
  String get openWithMobile => 'You can also choose Hazel from the Files app';

  @override
  String get recentlyPlayed => 'Recently played';

  @override
  String get search => 'Search';

  @override
  String get tabMe => 'Me';

  @override
  String get outsideSearch =>
      'Search covers videos on a server.\nChoose a server under “Servers” first.';

  @override
  String get outsideMe =>
      'Favorites and watch history are kept per server.\nChoose a server under “Servers” first.';

  @override
  String get goToServers => 'Go to Servers';

  @override
  String get enterServerFirst =>
      'Enter the server address first (tap “Change” above)';

  @override
  String get codeFormat => 'The access code is 12 letters and digits';

  @override
  String get clipboardEmpty => 'No invite link or access code on the clipboard';

  @override
  String get serverAddress => 'Server address';

  @override
  String get serverAddrHint => 'e.g. http://192.168.1.10:17680';

  @override
  String get serverAddrHelp =>
      'Self-hosted: the address is on the server\'s settings page';

  @override
  String get restoreDefault => 'Reset';

  @override
  String get ok => 'OK';

  @override
  String get addrMustHttp =>
      'Invalid address: it must start with http:// or https://';

  @override
  String get loginIntro =>
      'Open the invite link from the admin to connect automatically. You can also paste the link or type the access code.';

  @override
  String get noServerYet => 'No server set';

  @override
  String get change => 'Change';

  @override
  String get accessCode => 'Access code';

  @override
  String get pasteInvite => 'Paste invite link';

  @override
  String get connecting => 'Connecting…';

  @override
  String get connect => 'Connect';

  @override
  String get skipToLocal => 'Not now, watch videos on this device';

  @override
  String get backAgain => 'Press back again to exit';

  @override
  String get tabLocal => 'Local';

  @override
  String get updBadFile =>
      'The download failed verification. Please try again.';

  @override
  String get updUnzipFailed => 'Couldn\'t unpack the update';

  @override
  String get updNoApp => 'No app found in the update package';

  @override
  String get updNoPath => 'Couldn\'t locate the installed app';

  @override
  String get updFound => 'Update available';

  @override
  String get updInstalling => 'Installing. The app will reopen automatically…';

  @override
  String get updateNow => 'Update now';

  @override
  String get collapseQ => 'Close (Q)';

  @override
  String get searchHint => 'Search titles or categories';

  @override
  String get all => 'All';

  @override
  String get notFound => 'Nothing found';

  @override
  String get nowPlaying => 'Now playing';

  @override
  String get removeFromQueue => 'Remove from Up Next';

  @override
  String get addToQueue => 'Add to Up Next';

  @override
  String get removedFromQueue => 'Removed from Up Next';

  @override
  String get queueEmpty =>
      'Up Next is empty\nTap ⊕ next to a video in the library to add it';

  @override
  String get tapAgainClear => 'Tap again to clear';

  @override
  String get clear => 'Clear';

  @override
  String get langAuto => 'Auto-detect';

  @override
  String get langJa => 'Japanese';

  @override
  String get langEs => 'Spanish';

  @override
  String get langEn => 'English';

  @override
  String get langKo => 'Korean';

  @override
  String get langFr => 'French';

  @override
  String get langDe => 'German';

  @override
  String get langRu => 'Russian';

  @override
  String get langPt => 'Portuguese';

  @override
  String get langIt => 'Italian';

  @override
  String get stageQueued => 'Queued';

  @override
  String get stageExtract => 'Extracting audio';

  @override
  String get stageTranscribe => 'Transcribing speech';

  @override
  String get stageTranslate => 'Translating to Chinese';

  @override
  String get subNoSpeech =>
      'No speech detected (it may be all music or silence)';

  @override
  String get subReady => 'Subtitles are ready';

  @override
  String get subCancel => 'Cancel';

  @override
  String get off => 'Off';

  @override
  String get subChinese => 'Chinese';

  @override
  String get subOriginal => 'Original';

  @override
  String get subBoth => 'Both';

  @override
  String get subRegenEllipsis => 'Regenerate…';

  @override
  String get subDelete => 'Delete subtitles';

  @override
  String get subUnavailable =>
      'This video has no subtitles, and the server can\'t generate them right now.';

  @override
  String get subSrtTip =>
      'You can also put an .srt file with the same name (e.g. “Title.zh.srt”) next to the video. It loads automatically.';

  @override
  String get subWhichLang => 'What language is spoken in the video?';

  @override
  String get subLangTip =>
      'Auto-detect can guess wrong when the video opens with music or silence. Pick the language if you know it.';

  @override
  String get back => 'Back';

  @override
  String get subRegen => 'Regenerate';

  @override
  String get subGenerate => 'Generate subtitles';

  @override
  String get subtitles => 'Subtitles';

  @override
  String get disconnectTitle => 'Disconnect?';

  @override
  String get disconnectBody =>
      'You\'ll need this server\'s access code to connect again. Favorites and watch history stay on this device. If you just want another server, use “Switch server” instead.';

  @override
  String get disconnect => 'Disconnect';

  @override
  String get thisDevice => 'This device';

  @override
  String get switchServer => 'Switch server';

  @override
  String get devices => 'Devices';

  @override
  String get devicesSub =>
      'Create access codes for new devices, revoke old ones';

  @override
  String get localVideosSub =>
      'Play videos stored on this device, without a server';

  @override
  String get clearHistoryTitle => 'Clear watch history?';

  @override
  String get clearHistoryBody => 'Resume positions will be cleared too.';

  @override
  String get historyEmpty => 'Nothing watched yet';

  @override
  String get favsEmpty =>
      'No favorites yet\nTap “Favorite” on the right side of the player';

  @override
  String get watchHistory => 'Watch history';

  @override
  String get myFavorites => 'Favorites';

  @override
  String get watched => 'Watched';

  @override
  String get secAppearance => 'Appearance';

  @override
  String get darkMode => 'Dark mode';

  @override
  String get darkModeSub => 'The player is always dark';

  @override
  String get muteOnStart => 'Mute on launch';

  @override
  String get muteOnStartOn => 'Always start muted';

  @override
  String get muteOnStartOff => 'Remember the last sound setting';

  @override
  String get showStats => 'Show playback stats';

  @override
  String get showStatsSub =>
      'Show startup time, seek time and the decoder on the player';

  @override
  String get secLocalData => 'Local data';

  @override
  String get favsAndHistory => 'Favorites and history';

  @override
  String get clearCache => 'Clear cache';

  @override
  String get clearCacheSub =>
      'Removes cached cover images. Favorites, history and sign-ins are kept.';

  @override
  String get cacheCleared => 'Cache cleared';

  @override
  String get secManage => 'Manage';

  @override
  String get server => 'Server';

  @override
  String get changeCode => 'Change access code';

  @override
  String get secOther => 'Other';

  @override
  String get checkUpdates => 'Check for updates';

  @override
  String get updCheckFailed => 'Update check failed. Check your network.';

  @override
  String get updChecking => 'Checking for updates…';

  @override
  String get about => 'About';

  @override
  String get android => 'Android';

  @override
  String get serverCopied => 'Server address copied';

  @override
  String get changeCodeTitle => 'Change access code?';

  @override
  String get changeCodeBody =>
      'This disconnects and returns to the access code screen. Favorites and watch history stay on this device.';

  @override
  String get changeCodeConfirm => 'Disconnect and re-enter';

  @override
  String get localhostWarn =>
      'Note: this device is connected via localhost, which other devices can\'t use. On the other device, enter the server\'s LAN address manually.';

  @override
  String get inviteKeyWarn =>
      'This link and code work like a key. Send them only to the person you\'re inviting.';

  @override
  String get codeCopied => 'Access code copied';

  @override
  String get copyCode => 'Copy access code';

  @override
  String get inviteCopied => 'Invite link copied';

  @override
  String get copyInvite => 'Copy invite link';

  @override
  String get inviteNewDevice => 'Invite a device';

  @override
  String get deviceNameHint => 'Device name, e.g. “Living room TV”';

  @override
  String get adminSub => 'Can manage other devices';

  @override
  String get deviceNameFirst => 'Give the device a name first';

  @override
  String get createInvite => 'Create invite';

  @override
  String get inviteCreated => 'Invite created';

  @override
  String get inviteDevice => 'Invite device';

  @override
  String get invite => 'Invite';

  @override
  String get tapAgainRevoke => 'Tap again to revoke';

  @override
  String get revoke => 'Revoke';

  @override
  String get searchHistory => 'Search history';

  @override
  String get categories => 'Categories';

  @override
  String get categoriesFailed => 'Couldn\'t load categories. Tap to retry.';

  @override
  String get newCodeTitle => 'Use the new access code?';

  @override
  String get newCodeBody =>
      'You received a new access code. This disconnects and reconnects with the new code. Favorites and watch history stay on this device.';

  @override
  String get sidebarTip => 'Sidebar (Ctrl/⌘+B)';

  @override
  String get light => 'Light';

  @override
  String get dark => 'Dark';

  @override
  String get searchTip => 'Search (/)';

  @override
  String get searchPrompt => 'Search for something';

  @override
  String get home => 'Home';

  @override
  String get connected => 'Connected';

  @override
  String get endedDesktop => 'Finished · press Space to replay';

  @override
  String get favorited => 'Favorited';

  @override
  String get unfavorited => 'Removed from favorites';

  @override
  String get favorite => 'Favorite';

  @override
  String get mute => 'Mute';

  @override
  String get unlock => 'Unlock';

  @override
  String get prevTip => 'Previous (PageUp)';

  @override
  String get nextTip => 'Next (PageDown)';

  @override
  String get inQueue => 'In Up Next';

  @override
  String get inQueueShort => 'In Up Next';

  @override
  String get upNext => 'Up Next';

  @override
  String get details => 'Details';

  @override
  String get detailsMore => 'Details ›';

  @override
  String get videoUnavailable => 'This video can\'t be loaded right now';

  @override
  String get pauseTip => 'Pause (Space)';

  @override
  String get playTip => 'Play (Space)';

  @override
  String get subtitlesTip => 'Subtitles (V)';

  @override
  String get lockTip => 'Lock controls';

  @override
  String get theaterExitTip => 'Exit theater mode (T)';

  @override
  String get theaterTip => 'Theater mode (T)';

  @override
  String get fullExitTip => 'Exit full screen (F / Esc)';

  @override
  String get fullTip => 'Full screen (F)';

  @override
  String get speed => 'Speed';

  @override
  String get normal => 'Normal';

  @override
  String get unmuteTip => 'Unmute (M)';

  @override
  String get muteTip => 'Mute (M)';

  @override
  String get fileUnplayable => 'This file can\'t be played';

  @override
  String get endedMobile => 'Finished. Tap the video to replay';

  @override
  String get lockedToast =>
      'Controls locked · tap the lock on the right to unlock';

  @override
  String get speedLockedToast =>
      'Locked at 2.0x · tap the label at the top to release';

  @override
  String get releaseToLock => 'Release to lock 2.0x';

  @override
  String get holdSpeed => '2.0x speed · swipe up to lock';

  @override
  String get unmute => 'Unmute';

  @override
  String get lockControls => 'Lock controls';

  @override
  String get removedFromQueueLong => 'Removed from Up Next';

  @override
  String get addedToQueue => 'Added to Up Next';

  @override
  String get landscape => 'Landscape';

  @override
  String get segmented => 'segmented';

  @override
  String get originalFile => 'original file';

  @override
  String get watchLandscape => '⤢ Watch in landscape';

  @override
  String get backToPortrait => 'Back to portrait';

  @override
  String get previous => 'Previous';

  @override
  String get next => 'Next';

  @override
  String get hintDoubleTap =>
      'Double-tap the left / right half: back / forward 10 s';

  @override
  String get hintDrag =>
      'Drag left or right: the further you drag, the further it jumps. It seeks when you let go';

  @override
  String get hintHold => 'Press and hold: 2x speed, swipe up to lock';

  @override
  String get hintPinch => 'Pinch: zoom the picture';

  @override
  String get gotIt => 'Got it';

  @override
  String get unlockControls => 'Unlock';

  @override
  String get related => 'Related';

  @override
  String get noRelated => 'No similar videos';

  @override
  String get decSoft => 'Software';

  @override
  String get brandName => 'Hazel';

  @override
  String get secPlayback => 'Playback';

  @override
  String get secConnection => 'Connection';

  @override
  String get language => 'Language';

  @override
  String get langSystem => 'System default';

  @override
  String signOutOf(Object name) {
    return 'Sign out of $name?';
  }

  @override
  String queueNextToast(Object title) {
    return 'Playing next from Up Next: $title';
  }

  @override
  String libraryUpdated(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n videos',
      one: '1 video',
    );
    return 'Library updated · $_temp0';
  }

  @override
  String libraryWithQueue(int n) {
    return 'Library · Up Next $n';
  }

  @override
  String errHttp(Object code) {
    return 'Unexpected response from the server (HTTP $code)';
  }

  @override
  String updDownloadHttp(Object code) {
    return 'Download failed (HTTP $code)';
  }

  @override
  String updDownloadErr(Object e) {
    return 'Download failed: $e';
  }

  @override
  String updNewVersion(Object v) {
    return 'Version $v is available';
  }

  @override
  String updSize(Object mb) {
    return 'Size $mb MB';
  }

  @override
  String updDownloading(Object pct) {
    return 'Downloading $pct%';
  }

  @override
  String watchedTo(Object t) {
    return 'Watched to $t';
  }

  @override
  String get queueTab => 'Up Next';

  @override
  String totalCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n videos',
      one: '1 video',
    );
    return '$_temp0';
  }

  @override
  String addedToQueueNth(int n) {
    return 'Added to Up Next · #$n';
  }

  @override
  String queueSummary(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n videos',
      one: '1 video',
    );
    return '$_temp0, played in order · hold ≡ on the right and drag to reorder';
  }

  @override
  String subAhead(int n) {
    return ' ($n ahead)';
  }

  @override
  String subDetected(Object lang) {
    return 'Detected: $lang · ';
  }

  @override
  String get subKeepWatching =>
      'You can keep watching. Subtitles appear when they\'re ready';

  @override
  String subLines(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n lines',
      one: '1 line',
    );
    return '$_temp0';
  }

  @override
  String get subOrigOnly => '· original only (not translated)';

  @override
  String subLastFailed(Object msg) {
    return 'Last attempt failed: $msg';
  }

  @override
  String connectedTo(Object name) {
    return 'Connected to $name';
  }

  @override
  String dataSummary(Object f, Object h, Object q) {
    return 'Favorites $f · History $h · Up Next $q';
  }

  @override
  String currentVersion(Object v) {
    return 'Version $v';
  }

  @override
  String upToDate(Object v) {
    return 'You\'re on the latest version ($v)';
  }

  @override
  String aboutLine(Object platform, Object v) {
    return 'Hazel for $platform $v';
  }

  @override
  String inviteHow(Object name) {
    return 'Invite “$name”: scan the code with that phone\'s camera, or send it the link.';
  }

  @override
  String get thisDeviceMark => ' (this device)';

  @override
  String codeEnding(Object last4) {
    return 'code ending in $last4';
  }

  @override
  String revoked(Object name) {
    return 'Revoked “$name”';
  }

  @override
  String noResultsFor(Object q) {
    return 'No videos found for “$q”';
  }

  @override
  String searchTitle(Object q) {
    return 'Search: $q';
  }

  @override
  String connectToQ(Object name) {
    return 'Connect to $name?';
  }

  @override
  String inviteSwitchBody(Object name) {
    return 'You received an invite. This switches from $name, the server you\'re on now, to the new one. The old one stays in your Servers list, so you can switch back anytime.';
  }

  @override
  String volumePct(int n) {
    return 'Volume $n%';
  }

  @override
  String subtitlesIs(Object mode) {
    return 'Subtitles: $mode';
  }

  @override
  String speedLockedAt(Object v) {
    return 'Locked at ${v}x · tap to release';
  }

  @override
  String speedAt(Object v) {
    return '${v}x speed';
  }

  @override
  String get secUnit => 's';

  @override
  String statsLine(Object start, Object api, Object first, Object seek) {
    return 'Start $start (URL $api + first frame $first)\nSeek $seek';
  }

  @override
  String resetZoom(Object z) {
    return 'Reset $z×';
  }

  @override
  String rating(Object s) {
    return 'Rating $s';
  }

  @override
  String decHard(Object hw) {
    return 'Hardware $hw';
  }
}
