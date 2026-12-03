// Flipper layout: Breeze Dark as shipped on Flipper One, plus our wallpaper and the Flipper head on the launcher.
loadTemplate("org.kde.plasma.desktop.defaultPanel")

var desktopsArray = desktopsForActivity(currentActivity());
for (var j = 0; j < desktopsArray.length; j++) {
    desktopsArray[j].wallpaperPlugin = 'org.kde.image';
    desktopsArray[j].currentConfigGroup = ['Wallpaper', 'org.kde.image', 'General'];
    desktopsArray[j].writeConfig('Image', 'file:///usr/share/wallpapers/Flipper');
}

// Kickoff's own defaults name kontact and discover, which this image does not install.
var panelsArray = panels();
for (var p = 0; p < panelsArray.length; p++) {
    var launchers = panelsArray[p].widgets('org.kde.plasma.kickoff');
    for (var k = 0; k < launchers.length; k++) {
        launchers[k].currentConfigGroup = ['General'];
        launchers[k].writeConfig('favorites', 'preferred://browser,org.kde.konsole.desktop,systemsettings.desktop,org.kde.dolphin.desktop,org.kde.plasma-systemmonitor.desktop');
        // A path, not the icon name: by name Plasma renders it blurry. Not "-symbolic" either,
        // Plasma would recolor the head into a single color.
        launchers[k].writeConfig('icon', '/usr/share/icons/Flipper/places/scalable/start-here-kde.svg');
    }
}
