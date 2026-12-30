#include <QAbstractEventDispatcher>
#include <QApplication>
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QEvent>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QFont>
#include <QGuiApplication>
#include <QIcon>
#include <QPalette>
#include <QSettings>
#include <QStandardPaths>
#include <QStyle>
#include <QTimeZone>
#include <QTimer>
#include <QWidget>

#include <memory>

#include <private/qgenericunixtheme_p.h>
#include <qpa/qplatformthemeplugin.h>

#include <KColorScheme>
#include <KIconEngine>
#include <KIconLoader>
#include <KIconTheme>
#include <KSharedConfig>

namespace {

bool isUmbrielDesktop()
{
    return qEnvironmentVariable("XDG_CURRENT_DESKTOP")
        .contains(QStringLiteral("umbriel"), Qt::CaseInsensitive);
}

QString configRoot()
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    return dir.isEmpty() ? (QDir::homePath() + QStringLiteral("/.config")) : dir;
}

void syncAccentRole(QPalette &pal)
{
    for (const auto group : {QPalette::Active, QPalette::Inactive, QPalette::Disabled}) {
        const QColor hi = pal.color(group, QPalette::Highlight);
        if (hi.isValid()) {
            pal.setColor(group, QPalette::Accent, hi);
        }
    }
}

class UmbrielPlatformTheme;

class UmbrielThemeController : public QObject
{
    Q_OBJECT

public:
    explicit UmbrielThemeController(UmbrielPlatformTheme *theme);
    ~UmbrielThemeController() override;

    void attachToApp();
    void ensureRuntimeHooks();
    void applyPaletteToApp(bool refreshIcons);
    void applyIconsToApp();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void setupWatcher();
    void updateWatchPaths();
    void onWatcherTriggered();

    UmbrielPlatformTheme *m_theme = nullptr;
    QFileSystemWatcher *m_watcher = nullptr;
    QTimer *m_debounce = nullptr;
    QByteArray m_lastPaletteBytes;
    QDateTime m_lastIconMtime;
    QString m_lastIconName;
    bool m_applying = false;
    bool m_attached = false;
    bool m_runtimeInitialized = false;
};

class UmbrielPlatformTheme : public QGenericUnixTheme
{
public:
    UmbrielPlatformTheme()
        : m_palettePath(configRoot() + QStringLiteral("/umbriel/qt-palette.ini"))
        , m_iconThemePath(configRoot() + QStringLiteral("/wildos/icon-theme"))
        , m_gtkSettingsPath(configRoot() + QStringLiteral("/gtk-3.0/settings.ini"))
        , m_systemFont(QStringLiteral("Noto Sans"), 10)
        , m_smallFont(QStringLiteral("Noto Sans"), 8)
        , m_fixedFont(QStringLiteral("JetBrainsMono Nerd Font"), 10)
    {
        if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE")) {
            qputenv("QT_QUICK_CONTROLS_STYLE", QByteArrayLiteral("org.kde.desktop"));
        }
        m_fixedFont.setStyleHint(QFont::Monospace);

        reloadFontData();
        reloadIconThemeData();
        reloadPaletteData();

        m_controller = std::make_unique<UmbrielThemeController>(this);
        m_controller->attachToApp();
    }

    ~UmbrielPlatformTheme() override = default;

    const QString &palettePath() const { return m_palettePath; }
    const QString &iconThemePath() const { return m_iconThemePath; }
    const QString &iconThemeName() const { return m_iconTheme; }
    const QPalette &currentPalette() const { return m_palette; }

    QByteArray readPaletteBytes() const
    {
        QFile f(m_palettePath);
        if (!f.open(QIODevice::ReadOnly)) {
            return {};
        }
        return f.readAll();
    }

    void reloadPaletteData()
    {
        if (QFileInfo::exists(m_palettePath)) {
            auto fullCfg = KSharedConfig::openConfig(m_palettePath);
            fullCfg->reparseConfiguration();
            auto simpleCfg = KSharedConfig::openConfig(m_palettePath, KConfig::SimpleConfig);
            simpleCfg->reparseConfiguration();

            m_palette = KColorScheme::createApplicationPalette(fullCfg);
        } else {
            m_palette = QPalette();
        }
        syncAccentRole(m_palette);
    }

    void reloadIconThemeData()
    {
        QString theme;
        QFile f(m_iconThemePath);
        if (f.open(QIODevice::ReadOnly | QIODevice::Text)) {
            theme = QString::fromUtf8(f.readLine()).trimmed();
        }
        if (theme.isEmpty()) {
            theme = QStringLiteral("WildOS-Papirus");
        }
        m_iconTheme = theme;
        KIconTheme::forceThemeForTests(m_iconTheme);
        KIconTheme::reconfigure();
    }

    void reloadFontData()
    {
        if (!QFileInfo::exists(m_gtkSettingsPath)) {
            return;
        }
        QSettings gtk(m_gtkSettingsPath, QSettings::IniFormat);
        gtk.beginGroup(QStringLiteral("Settings"));
        const QString raw = gtk.value(QStringLiteral("gtk-font-name")).toString().trimmed();
        gtk.endGroup();
        if (raw.isEmpty()) {
            return;
        }
        const int comma = raw.lastIndexOf(QLatin1Char(','));
        QString family = raw;
        int pt = 10;
        if (comma > 0) {
            family = raw.left(comma).trimmed();
            bool ok = false;
            const int parsed = raw.mid(comma + 1).trimmed().toInt(&ok);
            if (ok && parsed > 4) {
                pt = parsed;
            }
        } else {
            const int space = raw.lastIndexOf(QLatin1Char(' '));
            if (space > 0) {
                bool ok = false;
                const int parsed = raw.mid(space + 1).trimmed().toInt(&ok);
                if (ok && parsed > 4) {
                    family = raw.left(space).trimmed();
                    pt = parsed;
                }
            }
        }
        if (!family.isEmpty()) {
            m_systemFont = QFont(family, pt);
            m_smallFont = QFont(family, qMax(7, pt - 2));
        }
    }

    const QPalette *palette(Palette type = SystemPalette) const override
    {
        if (type == SystemPalette) {
            return &m_palette;
        }
        return nullptr;
    }

    Qt::ColorScheme colorScheme() const override
    {
        const QColor win = m_palette.color(QPalette::Window);
        if (win.isValid()) {
            return win.lightness() < 128 ? Qt::ColorScheme::Dark : Qt::ColorScheme::Light;
        }
        return Qt::ColorScheme::Dark;
    }

    const QFont *font(Font type = SystemFont) const override
    {
        switch (type) {
        case FixedFont:
            return &m_fixedFont;
        case SmallFont:
        case MiniFont:
            return &m_smallFont;
        default:
            return &m_systemFont;
        }
    }

    QVariant themeHint(ThemeHint hint) const override
    {
        switch (hint) {
        case StyleNames:
            return QStringList{QStringLiteral("Breeze"), QStringLiteral("Fusion")};
        case SystemIconThemeName:
            return m_iconTheme;
        case SystemIconFallbackThemeName:
            return QStringLiteral("breeze-dark");
        case IconThemeSearchPaths: {
            QStringList paths;
            const QString localIcons = QDir::homePath() + QStringLiteral("/.local/share/icons");
            const QString homeIcons = QDir::homePath() + QStringLiteral("/.icons");
            if (QDir(localIcons).exists()) {
                paths.append(localIcons);
            }
            if (QDir(homeIcons).exists()) {
                paths.append(homeIcons);
            }
            for (const QString &p : QGenericUnixTheme::xdgIconThemePaths()) {
                if (!paths.contains(p)) {
                    paths.append(p);
                }
            }
            return paths;
        }
        case ShowIconsInMenus:
            return true;
        case DialogButtonBoxButtonsHaveIcons:
            return true;
        default:
            return QGenericUnixTheme::themeHint(hint);
        }
    }

    QIconEngine *createIconEngine(const QString &iconName) const override
    {
        if (qobject_cast<QGuiApplication *>(QCoreApplication::instance()) && !QCoreApplication::closingDown()) {
            return new KIconEngine(iconName, KIconLoader::global());
        }
        return QGenericUnixTheme::createIconEngine(iconName);
    }

private:
    QString m_palettePath;
    QString m_iconThemePath;
    QString m_gtkSettingsPath;
    QString m_iconTheme;
    QPalette m_palette;
    QFont m_systemFont;
    QFont m_smallFont;
    QFont m_fixedFont;
    std::unique_ptr<UmbrielThemeController> m_controller;
};

UmbrielThemeController::UmbrielThemeController(UmbrielPlatformTheme *theme)
    : m_theme(theme)
{
    m_lastPaletteBytes = m_theme->readPaletteBytes();
    m_lastIconMtime = QFileInfo(m_theme->iconThemePath()).lastModified(QTimeZone::UTC);
    m_lastIconName = m_theme->iconThemeName();
}

UmbrielThemeController::~UmbrielThemeController()
{
    if (m_attached && QCoreApplication::instance() && !QCoreApplication::closingDown()) {
        QCoreApplication::instance()->removeEventFilter(this);
    }
}

void UmbrielThemeController::attachToApp()
{
    QCoreApplication *app = QCoreApplication::instance();
    if (!app) {
        return;
    }
    if (!m_attached) {
        m_attached = true;
        m_applying = true;
        app->setProperty("KDE_COLOR_SCHEME_PATH", m_theme->palettePath());
        m_applying = false;
        app->installEventFilter(this);
    }
    if (QAbstractEventDispatcher::instance()) {
        ensureRuntimeHooks();
    }
}

void UmbrielThemeController::ensureRuntimeHooks()
{
    if (m_runtimeInitialized || !QCoreApplication::instance() || QCoreApplication::closingDown()) {
        return;
    }
    if (!QAbstractEventDispatcher::instance()) {
        return;
    }
    m_runtimeInitialized = true;
    setupWatcher();
    QTimer::singleShot(0, this, [this]() {
        if (!QCoreApplication::instance() || QCoreApplication::closingDown()) {
            return;
        }
        if (QIcon::themeName() != m_theme->iconThemeName()) {
            QIcon::setThemeName(m_theme->iconThemeName());
        }
        const QString prop = QCoreApplication::instance()->property("KDE_COLOR_SCHEME_PATH").toString();
        if (prop != m_theme->palettePath()) {
            applyPaletteToApp(false);
        }
    });
}

void UmbrielThemeController::setupWatcher()
{
    if (m_watcher) {
        return;
    }
    auto *watcher = new QFileSystemWatcher(this);
    auto *debounce = new QTimer(this);
    debounce->setSingleShot(true);
    debounce->setInterval(80);
    m_watcher = watcher;
    m_debounce = debounce;

    updateWatchPaths();

    connect(m_watcher, &QFileSystemWatcher::fileChanged, this, [this](const QString &) {
        m_debounce->start();
    });
    connect(m_watcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &) {
        m_debounce->start();
    });
    connect(m_debounce, &QTimer::timeout, this, &UmbrielThemeController::onWatcherTriggered);
}

void UmbrielThemeController::updateWatchPaths()
{
    if (!m_watcher) {
        return;
    }
    const QStringList dirs = {
        QFileInfo(m_theme->palettePath()).absolutePath(),
        QFileInfo(m_theme->iconThemePath()).absolutePath(),
    };
    for (const QString &d : dirs) {
        if (QDir(d).exists() && !m_watcher->directories().contains(d)) {
            m_watcher->addPath(d);
        }
    }
    const QStringList files = {
        m_theme->palettePath(),
        m_theme->iconThemePath(),
    };
    for (const QString &f : files) {
        if (QFileInfo::exists(f) && !m_watcher->files().contains(f)) {
            m_watcher->addPath(f);
        }
    }
}

void UmbrielThemeController::onWatcherTriggered()
{
    if (!QCoreApplication::instance() || QCoreApplication::closingDown()) {
        return;
    }
    updateWatchPaths();

    const QByteArray newBytes = m_theme->readPaletteBytes();
    if (!newBytes.isEmpty() && newBytes != m_lastPaletteBytes) {
        m_lastPaletteBytes = newBytes;
        m_theme->reloadPaletteData();
        applyPaletteToApp(true);
    }

    const QDateTime newIconMtime = QFileInfo(m_theme->iconThemePath()).lastModified(QTimeZone::UTC);
    m_theme->reloadIconThemeData();
    if (newIconMtime != m_lastIconMtime || m_theme->iconThemeName() != m_lastIconName) {
        m_lastIconMtime = newIconMtime;
        m_lastIconName = m_theme->iconThemeName();
        applyIconsToApp();
    }
}

void UmbrielThemeController::applyPaletteToApp(bool refreshIcons)
{
    QCoreApplication *app = QCoreApplication::instance();
    if (!app || QCoreApplication::closingDown() || m_applying) {
        return;
    }
    m_applying = true;
    app->setProperty("KDE_COLOR_SCHEME_PATH", m_theme->palettePath());

    const QPalette &pal = m_theme->currentPalette();
    if (qobject_cast<QApplication *>(app)) {
        QApplication::setPalette(pal);
        for (QWidget *w : QApplication::allWidgets()) {
            w->update();
        }
    } else if (qobject_cast<QGuiApplication *>(app)) {
        QGuiApplication::setPalette(pal);
    }

    if (refreshIcons && qobject_cast<QGuiApplication *>(app)) {
        KIconLoader::global()->newIconLoader();
    }
    m_applying = false;
}

void UmbrielThemeController::applyIconsToApp()
{
    QCoreApplication *app = QCoreApplication::instance();
    if (!app || !qobject_cast<QGuiApplication *>(app) || QCoreApplication::closingDown()) {
        return;
    }
    const QString target = m_theme->iconThemeName();
    QIcon::setThemeName(QString());
    QIcon::setThemeName(target);
    KIconLoader::global()->newIconLoader();
    if (qobject_cast<QApplication *>(app)) {
        for (QWidget *w : QApplication::allWidgets()) {
            w->update();
        }
    }
}

bool UmbrielThemeController::eventFilter(QObject *watched, QEvent *event)
{
    if (!m_runtimeInitialized && QAbstractEventDispatcher::instance()) {
        ensureRuntimeHooks();
    }
    if (watched == QCoreApplication::instance() && !m_applying
        && event->type() == QEvent::DynamicPropertyChange) {
        auto *propEvent = static_cast<QDynamicPropertyChangeEvent *>(event);
        if (propEvent->propertyName() == "KDE_COLOR_SCHEME_PATH") {
            const QString val = watched->property("KDE_COLOR_SCHEME_PATH").toString();
            if (val != m_theme->palettePath()) {
                m_applying = true;
                watched->setProperty("KDE_COLOR_SCHEME_PATH", m_theme->palettePath());
                m_applying = false;
                QMetaObject::invokeMethod(this, [this]() {
                    applyPaletteToApp(false);
                }, Qt::QueuedConnection);
            }
        }
    }
    return QObject::eventFilter(watched, event);
}

class UmbrielPlatformThemePlugin : public QPlatformThemePlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QPlatformThemeFactoryInterface_iid FILE "umbriel-platformtheme.json")

public:
    QPlatformTheme *create(const QString &key, const QStringList &paramList) override
    {
        Q_UNUSED(paramList);
        if (!isUmbrielDesktop()) {
            return nullptr;
        }
        if (key.compare(QStringLiteral("umbriel"), Qt::CaseInsensitive) == 0
            || key.compare(QStringLiteral("qt6ct"), Qt::CaseInsensitive) == 0) {
            return new UmbrielPlatformTheme();
        }
        return nullptr;
    }
};

} // namespace

#include "umbriel-platformtheme.moc"