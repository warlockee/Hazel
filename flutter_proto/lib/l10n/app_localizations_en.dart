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
      'Shown only on this device. Leave blank to show the server address.';

  @override
  String get removeServerBody =>
      'Removing this server deletes its connection details, favorites, and watch history from this device. You\'ll need the access code to reconnect.';

  @override
  String get signOutAndRemove => 'Remove';

  @override
  String get tabServers => 'Servers';

  @override
  String get settings => 'Settings';

  @override
  String get serversEmpty =>
      'No servers yet. Open an invite link from the admin to connect automatically, or add one manually.';

  @override
  String get serversPick =>
      'Choose a server. Each one has its own access code, which you can get from its admin.';

  @override
  String get needCodeAgain => 'Re-enter access code';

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
  String get urlHint => 'Video URL or share link';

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
  String get tapToSwitch => 'Switch to this server';

  @override
  String get serverList => 'Server list';

  @override
  String get serverListSub => 'Add, rename, or remove servers';

  @override
  String get errTimeout => 'Connection to the server timed out';

  @override
  String get errOffline => 'Can\'t reach the server. Check your connection.';

  @override
  String get errCodeExpired =>
      'This access code is no longer valid. Enter a valid access code to reconnect.';

  @override
  String get errTooMany => 'Too many failed attempts. Try again later.';

  @override
  String get errBadResponse => 'Unexpected response from the server';

  @override
  String get errNeedAdmin => 'Admin access required';

  @override
  String get errFailed => 'Something went wrong';

  @override
  String get errNoUrl => 'Couldn\'t get a playback URL';

  @override
  String get updBadPackage => 'Couldn\'t verify the download. Try again.';

  @override
  String get updNeedPermission =>
      'Tap Open Settings and allow Hazel to install unknown apps. Then return here and tap Install.';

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
  String get localPermTitle => 'Start with what’s on this device';

  @override
  String get localStart => 'Open a video and start watching';

  @override
  String get serversEmptyTitle => 'No library connected yet';

  @override
  String get pickServerFirst => 'Choose a library first';

  @override
  String get localPermBody =>
      'Allow Hazel to access your videos to see them here.\nYour videos stay on this device and are never uploaded.\nYou can also choose “Open file or URL” to play a video without granting access.';

  @override
  String get allowVideos => 'Allow access to videos';

  @override
  String get localEmpty => 'No videos on this device yet';

  @override
  String get localPartial => 'Only the videos you chose for Hazel are listed';

  @override
  String get localPhotosOff => 'Videos in Photos aren’t listed yet';

  @override
  String get filesHint =>
      'Videos in Photos are listed on the Local tab. Put other videos in the Hazel folder in the Files app and they’ll appear there too.\nWhen choosing a file, tap ‹ at the top left to see other folders.';

  @override
  String get localPickMore => 'Choose more';

  @override
  String get cloudFetching =>
      'This video is in iCloud. It will play once it’s downloaded';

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
      'Search for videos on a server.\nGo to Servers and choose one to get started.';

  @override
  String get outsideMe =>
      'Each server has its own favorites and watch history.\nGo to Servers and choose one to get started.';

  @override
  String get goToServers => 'Go to Servers';

  @override
  String get enterServerFirst =>
      'Enter the server address first (use “Enter” above)';

  @override
  String get codeFormat =>
      'Access codes are 12 characters: letters and numbers only';

  @override
  String get clipboardEmpty => 'No invite link or access code on the clipboard';

  @override
  String get serverAddress => 'Server address';

  @override
  String get serverAddrHint => 'e.g. http://192.168.1.10:17680';

  @override
  String get serverAddrHelp =>
      'If you set up the server yourself, you can find its address in the server settings.';

  @override
  String get ok => 'OK';

  @override
  String get addrMustHttp =>
      'Invalid address: it must start with http:// or https://';

  @override
  String get loginIntro =>
      'Open the invite link from the admin to connect automatically. You can also paste the link or type the access code.';

  @override
  String get noServerYet => 'No server address entered';

  @override
  String get change => 'Change';

  @override
  String get fillIn => 'Enter';

  @override
  String get accessCode => 'Access code';

  @override
  String get pasteInvite => 'Paste invite link';

  @override
  String get connecting => 'Connecting…';

  @override
  String get connect => 'Connect';

  @override
  String get skipToLocal => 'Watch local videos instead';

  @override
  String get backAgain => 'Press Back again to exit';

  @override
  String get tabLocal => 'Local';

  @override
  String get updBadFile => 'Couldn\'t verify the download. Try again.';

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
  String get collapseQ => 'Collapse (Q)';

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
      'Up Next is empty\nUse ⊕ next to a video in Library to add it';

  @override
  String get tapAgainClear => 'Press again to clear';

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
      'No speech detected. The video may contain only music or background sounds.';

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
      'You can also save an .srt file in the same folder as the video, for example Title.zh.srt for Title.mp4. Hazel loads it automatically.';

  @override
  String get subWhichLang => 'What language is spoken in the video?';

  @override
  String get subLangTip =>
      'Language detection may be less accurate if the video starts with music or silence. Choose the language if you know it.';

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
      'You\'ll need this server\'s access code to reconnect. Your favorites and watch history will stay on this device. To switch servers without disconnecting, choose “Switch server”.';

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
      'Create access codes for new devices and revoke access for others';

  @override
  String get localVideosSub =>
      'Play videos stored on this device, without a server';

  @override
  String get clearHistoryTitle => 'Clear watch history?';

  @override
  String get clearHistoryBody =>
      'This will also clear your saved playback progress.';

  @override
  String get historyEmpty => 'No watch history yet';

  @override
  String get favsEmpty =>
      'No favorites yet\nUse “Favorite” on the right side of the player';

  @override
  String get watchHistory => 'Watch history';

  @override
  String get myFavorites => 'Favorites';

  @override
  String get watched => 'Watched';

  @override
  String get secAppearance => 'Appearance';

  @override
  String get toDay => 'Switch to daylight';

  @override
  String get toNight => 'Switch to moonlight';

  @override
  String get gallery => 'Gallery';

  @override
  String get gallerySub =>
      'Thirty paintings, each in daylight and moonlight. Tap one to view it full screen, then swipe sideways for the next or up to change the light.';

  @override
  String get galleryCredit => 'AI-assisted, after Van Gogh’s originals';

  @override
  String get gallerySubDesktop =>
      'Thirty paintings, each in daylight and moonlight. Click one to view it full screen: ← → for the next, D to change the light, Esc to leave.';

  @override
  String get artStart => 'View full screen';

  @override
  String get artPrev => 'Previous painting';

  @override
  String get artNext => 'Next painting';

  @override
  String get artDay => 'Daylight';

  @override
  String get artNight => 'Moonlight';

  @override
  String get artToDay => 'Show daylight';

  @override
  String get artToNight => 'Show moonlight';

  @override
  String get artFill => 'Fill the screen (crops the edges)';

  @override
  String get artWhole => 'Show the whole painting';

  @override
  String get artClose => 'Close gallery';

  @override
  String get idleArt => 'Show a painting when idle';

  @override
  String get idleArtOff => 'Off';

  @override
  String idleArtAfter(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n minutes',
      one: '1 minute',
    );
    return 'After $_temp0 without a touch';
  }

  @override
  String get darkMode => 'Dark mode';

  @override
  String get darkModeSub => 'The player is always dark';

  @override
  String get muteOnStart => 'Mute on launch';

  @override
  String get muteOnStartOn => 'Always start muted';

  @override
  String get muteOnStartOff => 'Remember whether sound was on or off';

  @override
  String get showStats => 'Show playback stats';

  @override
  String get showStatsSub =>
      'Show startup time, seek time, and decoding method during playback';

  @override
  String get secLocalData => 'Local data';

  @override
  String get favsAndHistory => 'Favorites and watch history';

  @override
  String get clearCache => 'Clear cache';

  @override
  String get clearCacheSub =>
      'Removes cached cover images. Favorites, watch history, and saved connections are kept.';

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
  String get updCheckFailed =>
      'Couldn\'t check for updates. Check your connection.';

  @override
  String get updChecking => 'Checking for updates…';

  @override
  String get about => 'About';

  @override
  String get android => 'Android';

  @override
  String get serverCopied => 'Server address copied';

  @override
  String get licenses => 'Open-source licenses';

  @override
  String get licensesLine =>
      'The player core (mpv and FFmpeg, LGPL) and the other open-source software in Hazel';

  @override
  String get changeCodeTitle => 'Change access code?';

  @override
  String get changeCodeBody =>
      'You\'ll be disconnected and asked to enter an access code. Your favorites and watch history will stay on this device.';

  @override
  String get changeCodeConfirm => 'Disconnect and enter code';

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
  String get tapAgainRevoke => 'Press again to revoke access';

  @override
  String get revoke => 'Revoke';

  @override
  String get searchHistory => 'Search history';

  @override
  String get categories => 'Categories';

  @override
  String get categoriesFailed => 'Couldn\'t load categories. Retry';

  @override
  String get newCodeTitle => 'Use the new access code?';

  @override
  String get newCodeBody =>
      'You\'ve received a new access code. Hazel will disconnect and reconnect using the new code. Your favorites and watch history will stay on this device.';

  @override
  String get sidebarTip => 'Sidebar (Ctrl/⌘+B)';

  @override
  String get searchTip => 'Search (/)';

  @override
  String get searchPrompt => 'Search for videos';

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
  String get prevTip => 'Previous (Page Up)';

  @override
  String get nextTip => 'Next (Page Down)';

  @override
  String get inQueue => 'In Up Next';

  @override
  String get videoUnavailable => 'This video can\'t be loaded right now';

  @override
  String get netWaiting => 'Connection lost. Playback resumes when it\'s back.';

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
  String speedLockedToast(Object v) {
    return 'Locked at $v× · hold and swipe down to unlock';
  }

  @override
  String releaseToLock(Object v) {
    return 'Release to lock $v× speed';
  }

  @override
  String get swipeDownLock => 'Swipe down to lock';

  @override
  String get swipeDownUnlock => 'Swipe down to unlock';

  @override
  String get releaseToUnlock => 'Release to unlock speed';

  @override
  String get speedUnlockedToast => 'Speed unlocked';

  @override
  String get unmute => 'Unmute';

  @override
  String get lockControls => 'Lock controls';

  @override
  String get fullScreen => 'Full screen';

  @override
  String get landscape => 'Landscape';

  @override
  String get more => 'More';

  @override
  String get abLoop => 'A-B loop';

  @override
  String get abSetB => 'Set B';

  @override
  String get abClear => 'Stop loop';

  @override
  String abAToast(Object t) {
    return 'A at $t · tap again to set B';
  }

  @override
  String abOnToast(Object a, Object b) {
    return 'Looping $a – $b';
  }

  @override
  String get abOffToast => 'Loop off';

  @override
  String get abTooShort => 'B is too close to A; move and tap again';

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
      'Double-tap the left or right side to skip back or ahead 10 seconds';

  @override
  String get hintDrag =>
      'Drag left or right to rewind or fast-forward. Drag farther to skip more. Release to jump';

  @override
  String get hintHold =>
      'Press and hold for 2× speed; slide left for 1.5×, right for 3×. Swipe down to lock';

  @override
  String get hintPinch => 'Pinch to zoom';

  @override
  String get gotIt => 'Got it';

  @override
  String get unlockControls => 'Unlock';

  @override
  String get related => 'Related';

  @override
  String get relatedFilms => 'Related';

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
    return 'Remove $name from this device?';
  }

  @override
  String queueNextToast(Object title) {
    return 'Now playing from Up Next: $title';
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
    return '$_temp0 · plays in order · drag ≡ on the right to reorder';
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
    return 'Favorites $f · Watch history $h · Up Next $q';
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
    return 'To connect “$name”, scan the QR code with that device or open the invite link on it.';
  }

  @override
  String get thisDeviceMark => ' (this device)';

  @override
  String codeEnding(Object last4) {
    return 'code ending in $last4';
  }

  @override
  String revoked(Object name) {
    return 'Access revoked for “$name”';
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
    return 'Accepting this invite will switch you from $name to the new server. You can switch back to $name anytime in Servers.';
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
    return 'Locked at $v× · tap to unlock';
  }

  @override
  String speedAt(Object v) {
    return '$v× speed';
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

  @override
  String get remoteTitle => 'Remote access';

  @override
  String get remoteReady =>
      'Ready: devices away from home connect straight back to this server, with no relay in between.';

  @override
  String get remoteHard =>
      'On, but this server\'s router uses a new port for every connection. Most networks will connect; a few (where the other side does the same) won\'t. Plugging the server into your main router, or turning on UPnP there, usually fixes it.';

  @override
  String get remoteNoUdp =>
      'On, but this server can\'t send UDP, so only the slower TCP path works and some networks won\'t connect. Check whether a firewall blocks UDP.';

  @override
  String get remoteOffline =>
      'Can\'t reach the matchmaking service right now, so devices away from home can\'t connect back. Devices on the same network are unaffected. It retries by itself.';

  @override
  String get remoteOff =>
      'Off. When on, devices away from home connect straight back to this server (set HAZEL_REMOTE=on on the server and allow its port).';

  @override
  String get remoteMapped => 'router port opened';

  @override
  String remoteId(Object fp, Object port) {
    return 'Server identity $fp… · port $port';
  }

  @override
  String get tracks => 'Tracks';

  @override
  String get audioTracks => 'Audio';

  @override
  String get embeddedSubs => 'Subtitle tracks';

  @override
  String get trackOff => 'Off';

  @override
  String get trackDefault => 'default';

  @override
  String get trackImageSub => 'image';

  @override
  String get loadSubFile => 'Load subtitle file…';

  @override
  String get subLoadFailed => 'Couldn\'t load that subtitle';

  @override
  String get share => 'Share';

  @override
  String get shareHow =>
      'They watch it in a browser, with nothing to install. The link opens only this film.';

  @override
  String get shareDays => 'Link works for';

  @override
  String nDays(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String shareFrom(String time) {
    return 'Start at $time';
  }

  @override
  String get shareSend => 'Send link';

  @override
  String get shareMake => 'Create link';

  @override
  String get shareCopy => 'Copy link';

  @override
  String get shareCopied => 'Share link copied';

  @override
  String get watchTogetherWeb => 'Watch together in the browser';

  @override
  String get openBrowserFailed => 'Couldn\'t open the browser';

  @override
  String get sharedFilm => 'A film shared with you';

  @override
  String get shareWhySignal =>
      'Can\'t reach the connection service. Check your network and try again.';

  @override
  String get shareWhyOffline =>
      'Their server is offline right now. Try again later.';

  @override
  String get shareWhyOld =>
      'Their server is too old for playing links in the app. Ask them to update it, or open the link in a browser.';

  @override
  String get shareWhyExpired =>
      'This share has expired or was stopped. Ask for a new link.';

  @override
  String get shareWhyDenied =>
      'This link is incomplete or no longer valid. Ask for the full link again.';

  @override
  String get shareWhyBusy =>
      'Too many people are watching with this link. Try again when someone leaves.';

  @override
  String get shareWhySlow => 'Too many tries. Wait a minute.';

  @override
  String get shareWhyUnreachable =>
      'This network can\'t get through. Try mobile data or another Wi‑Fi.';

  @override
  String get shareWhyLost => 'The connection dropped. Try again.';

  @override
  String get shareWhyFull =>
      'This link has already been opened on too many devices. Ask for a new one.';

  @override
  String shareWhyFullBy(String by) {
    return 'This link has already been opened on too many devices. Ask $by for a new one.';
  }

  @override
  String get shareWhyGone => 'This film is no longer in their library.';

  @override
  String get shareWhyApp =>
      'This version of the app can\'t play share links. Open the link in a browser.';

  @override
  String get shareWhyOther => 'Something went wrong. Try again.';

  @override
  String get delete => 'Delete';

  @override
  String get deleted => 'Deleted';

  @override
  String get deleteFailed => 'This video can’t be deleted';

  @override
  String get deleteOneTitle => 'Delete this video?';

  @override
  String deleteManyTitle(int n) {
    return 'Delete $n videos?';
  }

  @override
  String get deleteForever =>
      'Permanently removed from this device. This can’t be undone.';

  @override
  String get deleteToTrash => 'Moved to the Trash.';

  @override
  String get deleteToBin => 'Moved to the Recycle Bin.';

  @override
  String get selectVideos => 'Select';

  @override
  String get selectAll => 'Select all';

  @override
  String selectedVideos(int n) {
    return '$n selected';
  }

  @override
  String get renameVideo => 'Rename';

  @override
  String get renameBadChars => 'Names can’t include \\ / : * ? \" < > |';

  @override
  String get renameDot => 'Names can’t start with a period.';

  @override
  String get renameTaken => 'This folder already has a file with that name.';

  @override
  String get renameFailed =>
      'Couldn’t rename. The file may have moved, or it can’t be changed.';

  @override
  String get renamePhoto =>
      'iOS doesn’t let apps change file names in Photos. The new name shows only in Hazel.';

  @override
  String get renamePhotoAgain =>
      'Shows only in Hazel. Clear it to go back to the original name.';

  @override
  String get removeFromList => 'Remove from list';

  @override
  String get moveToTrash => 'Move to Trash';

  @override
  String get moveToBin => 'Move to Recycle Bin';

  @override
  String get coverName => 'Hazel';

  @override
  String get coverLine => 'Blink, and you’re in the story.';

  @override
  String coverResume(String title) {
    return 'Continue $title';
  }

  @override
  String get coverOpen => 'Roll up the painting and go to your videos';

  @override
  String get coverSetting => 'Opening painting';

  @override
  String get coverSettingSub =>
      'After a few hours away, open to a full painting. Tap to roll it up';
}
