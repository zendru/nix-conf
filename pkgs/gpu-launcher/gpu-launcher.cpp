#include <QApplication>
#include <QMainWindow>
#include <QListWidget>
#include <QLineEdit>
#include <QPushButton>
#include <QLabel>
#include <QVBoxLayout>
#include <QHBoxLayout>
#include <QFormLayout>
#include <QProcess>
#include <QProcessEnvironment>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QLocale>
#include <QSettings>
#include <QStandardPaths>
#include <QMessageBox>
#include <QStyle>
#include <QTextStream>
#include <QFont>
#include <algorithm>
#include <optional>

namespace {

struct GpuSpec {
    QString key;
    QString label;
    QString pciEnv;
    QString vkSelect;
    QString pciAddr;
};

const QVector<GpuSpec> &gpuSpecs()
{
    static const QVector<GpuSpec> specs = {
        {
            QStringLiteral("rx5500"),
            QStringLiteral("RX 5500 XT"),
            QStringLiteral("pci-0000_07_00_0"),
            QStringLiteral("1002:7340!"),
            QStringLiteral("0000:07:00.0"),
        },
        {
            QStringLiteral("rx7600"),
            QStringLiteral("RX 7600"),
            QStringLiteral("pci-0000_08_00_0"),
            QStringLiteral("1002:7480!"),
            QStringLiteral("0000:08:00.0"),
        },
    };
    return specs;
}

const GpuSpec *findGpu(const QString &key)
{
    const QString k = key.trimmed().toLower();
    for (const auto &gpu : gpuSpecs()) {
        if (k == gpu.key || k == gpu.label.toLower()
            || (k == QStringLiteral("5500") && gpu.key == QStringLiteral("rx5500"))
            || (k == QStringLiteral("7600") && gpu.key == QStringLiteral("rx7600")))
            return &gpu;
    }
    return nullptr;
}

QString findRenderNode(const QString &pciAddr)
{
    const QFileInfoList entries = QDir(QStringLiteral("/sys/class/drm"))
                                      .entryInfoList(
                                          QStringList() << QStringLiteral("renderD*"),
                                          QDir::AllEntries | QDir::NoDotAndDotDot | QDir::System);
    for (const QFileInfo &entry : entries) {
        const QFileInfo dev(QStringLiteral("/sys/class/drm/%1/device").arg(entry.fileName()));
        const QString target = dev.canonicalFilePath();
        if (QFileInfo(target).fileName() == pciAddr)
            return QStringLiteral("/dev/dri/%1").arg(entry.fileName());
    }
    return {};
}

struct DesktopApp {
    QString id;
    QString path;
    QString name;
    QString genericName;
    QString comment;
    QString icon;
    QString execRaw;
    QString workingDir;
    bool terminal = false;
};

QString unescapeDesktopValue(const QString &value)
{
    QString out;
    out.reserve(value.size());
    for (int i = 0; i < value.size(); ++i) {
        const QChar c = value.at(i);
        if (c == QLatin1Char('\\') && i + 1 < value.size()) {
            const QChar n = value.at(++i);
            if (n == QLatin1Char('s'))
                out += QLatin1Char(' ');
            else if (n == QLatin1Char('n'))
                out += QLatin1Char('\n');
            else if (n == QLatin1Char('t'))
                out += QLatin1Char('\t');
            else if (n == QLatin1Char('r'))
                out += QLatin1Char('\r');
            else if (n == QLatin1Char('\\'))
                out += QLatin1Char('\\');
            else {
                out += QLatin1Char('\\');
                out += n;
            }
        } else {
            out += c;
        }
    }
    return out.trimmed();
}

QString localizedKeyValue(const QHash<QString, QString> &keys, const QString &base)
{
    const QString locale = QLocale::system().name();
    QStringList candidates;
    candidates << QStringLiteral("%1[%2]").arg(base, locale);
    if (locale.contains(QLatin1Char('_')))
        candidates << QStringLiteral("%1[%2]").arg(base, locale.section(QLatin1Char('_'), 0, 0));
    candidates << base;
    for (const QString &candidate : candidates) {
        const auto it = keys.constFind(candidate);
        if (it != keys.constEnd() && !it->trimmed().isEmpty())
            return *it;
    }
    return {};
}

std::optional<DesktopApp> parseDesktopFile(const QString &path, const QString &id)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return std::nullopt;

    QHash<QString, QString> keys;
    QTextStream stream(&file);
    bool inDesktopEntry = false;
    while (!stream.atEnd()) {
        const QString line = stream.readLine();
        const QString trimmed = line.trimmed();
        if (trimmed.isEmpty() || trimmed.startsWith(QLatin1Char('#')))
            continue;
        if (trimmed.startsWith(QLatin1Char('[')) && trimmed.endsWith(QLatin1Char(']'))) {
            inDesktopEntry = trimmed == QStringLiteral("[Desktop Entry]");
            continue;
        }
        if (!inDesktopEntry)
            continue;
        const int eq = line.indexOf(QLatin1Char('='));
        if (eq <= 0)
            continue;
        const QString key = line.left(eq).trimmed();
        const QString value = unescapeDesktopValue(line.mid(eq + 1));
        keys.insert(key, value);
    }

    const QString type = keys.value(QStringLiteral("Type"));
    if (!type.isEmpty() && type != QStringLiteral("Application"))
        return std::nullopt;
    if (keys.value(QStringLiteral("Hidden")).compare(QStringLiteral("true"), Qt::CaseInsensitive) == 0)
        return std::nullopt;
    if (keys.value(QStringLiteral("NoDisplay")).compare(QStringLiteral("true"), Qt::CaseInsensitive) == 0)
        return std::nullopt;

    const QString execRaw = keys.value(QStringLiteral("Exec"));
    if (execRaw.trimmed().isEmpty())
        return std::nullopt;

    DesktopApp app;
    app.id = id;
    app.path = path;
    app.name = localizedKeyValue(keys, QStringLiteral("Name"));
    if (app.name.isEmpty())
        app.name = QFileInfo(path).completeBaseName();
    app.genericName = localizedKeyValue(keys, QStringLiteral("GenericName"));
    app.comment = localizedKeyValue(keys, QStringLiteral("Comment"));
    app.icon = keys.value(QStringLiteral("Icon"));
    app.execRaw = execRaw;
    app.workingDir = keys.value(QStringLiteral("Path"));
    app.terminal = keys.value(QStringLiteral("Terminal")).compare(QStringLiteral("true"), Qt::CaseInsensitive) == 0;
    return app;
}

QStringList desktopDirs()
{
    QStringList dirs;
    dirs << QDir::homePath() + QStringLiteral("/.local/share/applications");
    dirs << QStringLiteral("/run/current-system/sw/share/applications");
    dirs << QStringLiteral("/usr/share/applications");
    dirs << QStringLiteral("/var/lib/flatpak/exports/share/applications");
    dirs << QDir::homePath() + QStringLiteral("/.local/share/flatpak/exports/share/applications");
    return dirs;
}

QVector<DesktopApp> scanApps()
{
    QHash<QString, DesktopApp> apps;
    for (const QString &dirPath : desktopDirs()) {
        QDir dir(dirPath);
        if (!dir.exists())
            continue;
        QDirIterator it(dirPath, QStringList() << QStringLiteral("*.desktop"), QDir::Files,
                        QDirIterator::Subdirectories);
        while (it.hasNext()) {
            const QString path = it.next();
            QString id = dir.relativeFilePath(path);
            id.replace(QLatin1Char('/'), QLatin1Char('-'));
            if (apps.contains(id))
                continue;
            if (id == QStringLiteral("gpu-launcher.desktop"))
                continue;
            const auto parsed = parseDesktopFile(path, id);
            if (parsed)
                apps.insert(id, *parsed);
        }
    }

    QVector<DesktopApp> list;
    list.reserve(apps.size());
    for (const DesktopApp &app : apps)
        list.append(app);
    std::sort(list.begin(), list.end(), [](const DesktopApp &a, const DesktopApp &b) {
        const int cmp = QString::localeAwareCompare(a.name.toLower(), b.name.toLower());
        if (cmp != 0)
            return cmp < 0;
        return a.id < b.id;
    });
    return list;
}

QStringList tokenizeExec(const QString &command)
{
    QStringList tokens;
    QString current;
    bool inToken = false;
    QChar quote = QChar(0);
    for (int i = 0; i < command.size(); ++i) {
        const QChar c = command.at(i);
        if (quote != QChar(0)) {
            if (c == quote) {
                quote = QChar(0);
            } else if (quote == QLatin1Char('"') && c == QLatin1Char('\\') && i + 1 < command.size()) {
                const QChar next = command.at(i + 1);
                if (next == QLatin1Char('"') || next == QLatin1Char('\\') || next == QLatin1Char('$')
                    || next == QLatin1Char('`')) {
                    current += next;
                    ++i;
                } else {
                    current += c;
                }
            } else {
                current += c;
            }
            inToken = true;
        } else if (c.isSpace()) {
            if (inToken) {
                tokens << current;
                current.clear();
                inToken = false;
            }
        } else if (c == QLatin1Char('"') || c == QLatin1Char('\'')) {
            quote = c;
            inToken = true;
        } else if (c == QLatin1Char('\\') && i + 1 < command.size()) {
            current += command.at(++i);
            inToken = true;
        } else {
            current += c;
            inToken = true;
        }
    }
    if (inToken)
        tokens << current;
    return tokens;
}

QStringList expandExecToken(const QString &token, const DesktopApp &app)
{
    if (token == QStringLiteral("%i")) {
        if (app.icon.isEmpty())
            return {};
        return QStringList() << QStringLiteral("--icon") << app.icon;
    }
    if (token == QStringLiteral("%c"))
        return QStringList() << app.name;
    if (token == QStringLiteral("%k"))
        return QStringList() << app.path;

    QString out;
    out.reserve(token.size());
    bool changed = false;
    for (int i = 0; i < token.size(); ++i) {
        const QChar c = token.at(i);
        if (c != QLatin1Char('%') || i + 1 >= token.size()) {
            out += c;
            continue;
        }
        const QChar code = token.at(++i);
        changed = true;
        switch (code.unicode()) {
        case '%':
            out += QLatin1Char('%');
            break;
        case 'f':
        case 'F':
        case 'u':
        case 'U':
        case 'd':
        case 'D':
        case 'n':
        case 'N':
        case 'v':
        case 'm':
        case 'i':
            break;
        case 'c':
            out += app.name;
            break;
        case 'k':
            out += app.path;
            break;
        default:
            out += QLatin1Char('%');
            out += code;
            break;
        }
    }
    if (!changed)
        return QStringList() << token;
    if (out.isEmpty())
        return {};
    return QStringList() << out;
}

QStringList buildCommand(const DesktopApp &app)
{
    QStringList result;
    for (const QString &token : tokenizeExec(app.execRaw)) {
        const QStringList expanded = expandExecToken(token, app);
        for (const QString &arg : expanded) {
            if (!arg.isEmpty())
                result << arg;
        }
    }
    return result;
}

bool isChromiumLike(const DesktopApp &app, const QString &program)
{
    const QString id = app.id.toLower();
    const QString base = QFileInfo(program).fileName().toLower();
    const QString canonical = QFileInfo(program).canonicalFilePath().toLower();
    const QStringList idNeedles = {
        QStringLiteral("chrome"), QStringLiteral("chromium"), QStringLiteral("brave"),
        QStringLiteral("vivaldi"), QStringLiteral("edge"), QStringLiteral("equibop"),
        QStringLiteral("vesktop"), QStringLiteral("opencode-desktop"),
        QStringLiteral("vscode"), QStringLiteral("fluxer"),
    };
    for (const QString &needle : idNeedles) {
        if (id.contains(needle) || base.contains(needle))
            return true;
    }
    if (id == QStringLiteral("code.desktop") || id.startsWith(QStringLiteral("code-")))
        return true;
    return canonical.contains(QStringLiteral("/electron"))
           || canonical.contains(QStringLiteral("electron-unwrapped"))
           || canonical.contains(QStringLiteral("chrome"));
}

bool launchApp(const DesktopApp &app, const GpuSpec &gpu, QString *error)
{
    QStringList command = buildCommand(app);
    if (command.isEmpty()) {
        if (error)
            *error = QStringLiteral("Comando vazio no arquivo .desktop.");
        return false;
    }

    const QString renderNode = findRenderNode(gpu.pciAddr);
    if (renderNode.isEmpty()) {
        if (error)
            *error = QStringLiteral("A GPU %1 não foi encontrada neste boot (ex.: RX 5500 XT fica no vfio-pci no boot windows-vfio).")
                         .arg(gpu.label);
        return false;
    }

    if (isChromiumLike(app, command.first())) {
        bool alreadyHasOverride = false;
        for (const QString &arg : command) {
            if (arg.startsWith(QStringLiteral("--render-node-override="))) {
                alreadyHasOverride = true;
                break;
            }
        }
        if (!alreadyHasOverride)
            command << QStringLiteral("--render-node-override=%1").arg(renderNode);
    }

    QString program;
    QStringList args;
    if (app.terminal) {
        const QString terminal = QStandardPaths::findExecutable(QStringLiteral("konsole"));
        if (!terminal.isEmpty()) {
            program = terminal;
            args << QStringLiteral("-e");
            for (const QString &part : command)
                args << part;
        } else {
            program = command.takeFirst();
            args = command;
        }
    } else {
        program = command.takeFirst();
        args = command;
    }

    QProcess process;
    process.setProgram(program);
    process.setArguments(args);
    if (!app.workingDir.isEmpty() && QDir(app.workingDir).exists())
        process.setWorkingDirectory(app.workingDir);

    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("DRI_PRIME"), gpu.pciEnv);
    env.insert(QStringLiteral("MESA_VK_DEVICE_SELECT"), gpu.vkSelect);
    process.setProcessEnvironment(env);

    if (!process.startDetached()) {
        if (error)
            *error = QStringLiteral("Falha ao executar \"%1\".").arg(program);
        return false;
    }
    return true;
}

QIcon appIcon(const DesktopApp &app)
{
    if (!app.icon.isEmpty()) {
        if (app.icon.startsWith(QLatin1Char('/')))
            return QIcon(app.icon);
        const QIcon themed = QIcon::fromTheme(app.icon);
        if (!themed.isNull())
            return themed;
    }
    return QIcon::fromTheme(QStringLiteral("application-x-executable"));
}

class MainWindow : public QObject
{
public:
    explicit MainWindow(const QVector<DesktopApp> &apps) : apps(apps)
    {
        window.setWindowTitle(QStringLiteral("Launcher de GPU"));
        window.setWindowIcon(QIcon::fromTheme(QStringLiteral("gpu-launcher"),
                                              QIcon::fromTheme(QStringLiteral("video-display"))));
        window.resize(820, 600);

        auto *central = new QWidget(&window);
        auto *root = new QVBoxLayout(central);
        root->setContentsMargins(16, 14, 16, 14);
        root->setSpacing(10);

        auto *title = new QLabel(QStringLiteral("Launcher de GPU"), central);
        QFont titleFont = title->font();
        titleFont.setPointSize(titleFont.pointSize() + 4);
        titleFont.setBold(true);
        title->setFont(titleFont);
        root->addWidget(title);

        auto *subtitle = new QLabel(
            QStringLiteral("Escolha um aplicativo e em qual placa de vídeo abri-lo."), central);
        subtitle->setStyleSheet(QStringLiteral("color: palette(mid);"));
        root->addWidget(subtitle);

        search = new QLineEdit(central);
        search->setPlaceholderText(QStringLiteral("Pesquisar aplicativo..."));
        search->setClearButtonEnabled(true);
        root->addWidget(search);

        auto *content = new QHBoxLayout();
        root->addLayout(content, 1);

        list = new QListWidget(central);
        list->setIconSize(QSize(30, 30));
        list->setSpacing(1);
        list->setSelectionMode(QAbstractItemView::SingleSelection);
        content->addWidget(list, 3);

        auto *details = new QVBoxLayout();
        content->addLayout(details, 2);
        details->setSpacing(8);

        appName = new QLabel(central);
        QFont nameFont = appName->font();
        nameFont.setPointSize(nameFont.pointSize() + 2);
        nameFont.setBold(true);
        appName->setFont(nameFont);
        appName->setWordWrap(true);
        details->addWidget(appName);

        appComment = new QLabel(central);
        appComment->setWordWrap(true);
        appComment->setStyleSheet(QStringLiteral("color: palette(mid);"));
        details->addWidget(appComment);

        appCommand = new QLabel(central);
        appCommand->setWordWrap(true);
        appCommand->setTextInteractionFlags(Qt::TextSelectableByMouse);
        QFont mono(QStringLiteral("monospace"));
        mono.setStyleHint(QFont::Monospace);
        appCommand->setFont(mono);
        appCommand->setStyleSheet(QStringLiteral("color: palette(mid);"));
        details->addWidget(appCommand);

        lastChoice = new QLabel(central);
        lastChoice->setWordWrap(true);
        details->addWidget(lastChoice);
        details->addStretch(1);

        const auto &specs = gpuSpecs();
        QStringList specOrder = { specs.at(0).key, specs.at(1).key };
        for (const QString &key : specOrder) {
            const GpuSpec *gpu = findGpu(key);
            if (!gpu)
                continue;
            auto *button = new QPushButton(
                QStringLiteral("Abrir na %1").arg(gpu->label), central);
            button->setMinimumHeight(42);
            button->setStyleSheet(QStringLiteral("font-weight: 600;"));
            if (findRenderNode(gpu->pciAddr).isEmpty()) {
                button->setEnabled(false);
                button->setToolTip(
                    QStringLiteral("%1 não está disponível neste boot.").arg(gpu->label));
            }
            connect(button, &QPushButton::clicked, this, [this, gpu]() {
                launchSelected(*gpu);
            });
            details->addWidget(button);
        }

        auto *hint = new QLabel(
            QStringLiteral("Duplo clique abre com a última GPU escolhida para o app."), central);
        hint->setStyleSheet(QStringLiteral("color: palette(mid); font-size: 11px;"));
        root->addWidget(hint);

        window.setCentralWidget(central);

        connect(search, &QLineEdit::textChanged, this, [this](const QString &text) {
            filterItems(text);
        });
        connect(list, &QListWidget::currentItemChanged, this, [this](QListWidgetItem *current, QListWidgetItem *) {
            updateSelection(current);
        });
        connect(list, &QListWidget::itemDoubleClicked, this, [this](QListWidgetItem *item) {
            if (!item)
                return;
            const DesktopApp &app = this->apps.at(item->data(Qt::UserRole).toInt());
            const QString saved = settings.value(keyFor(app)).toString();
            const GpuSpec *gpu = findGpu(saved);
            if (!gpu || findRenderNode(gpu->pciAddr).isEmpty())
                gpu = findGpu(QStringLiteral("rx7600"));
            if (!gpu || findRenderNode(gpu->pciAddr).isEmpty())
                gpu = &gpuSpecs().at(0);
            launchSelected(*gpu);
        });

        populate();
    }

    void show() { window.show(); }

private:
    QMainWindow window;
    QVector<DesktopApp> apps;
    QListWidget *list = nullptr;
    QLineEdit *search = nullptr;
    QLabel *appName = nullptr;
    QLabel *appComment = nullptr;
    QLabel *appCommand = nullptr;
    QLabel *lastChoice = nullptr;
    QSettings settings{QSettings::IniFormat, QSettings::UserScope,
                       QStringLiteral("gpu-launcher"), QStringLiteral("state")};

    QString keyFor(const DesktopApp &app) const
    {
        return QStringLiteral("apps/") + app.id;
    }

    const DesktopApp *selectedApp() const
    {
        const QListWidgetItem *item = list->currentItem();
        if (!item)
            return nullptr;
        return &apps.at(item->data(Qt::UserRole).toInt());
    }

    void populate()
    {
        list->clear();
        for (int i = 0; i < apps.size(); ++i) {
            const DesktopApp &app = apps.at(i);
            auto *item = new QListWidgetItem(appIcon(app), app.name);
            item->setData(Qt::UserRole, i);
            if (!app.comment.isEmpty())
                item->setToolTip(app.comment);
            list->addItem(item);
        }
        if (list->count() > 0)
            list->setCurrentRow(0);
        updateSelection(list->currentItem());
    }

    void filterItems(const QString &text)
    {
        const QString needle = text.trimmed().toLower();
        for (int row = 0; row < list->count(); ++row) {
            QListWidgetItem *item = list->item(row);
            const DesktopApp &app = apps.at(item->data(Qt::UserRole).toInt());
            const bool match = needle.isEmpty() || app.name.toLower().contains(needle)
                               || app.genericName.toLower().contains(needle)
                               || app.comment.toLower().contains(needle)
                               || app.execRaw.toLower().contains(needle);
            item->setHidden(!match);
        }
        if (list->currentItem() && list->currentItem()->isHidden()) {
            for (int row = 0; row < list->count(); ++row) {
                if (!list->item(row)->isHidden()) {
                    list->setCurrentRow(row);
                    break;
                }
            }
        }
    }

    void updateSelection(QListWidgetItem *item)
    {
        if (!item) {
            appName->clear();
            appComment->clear();
            appCommand->clear();
            lastChoice->clear();
            return;
        }
        const DesktopApp &app = apps.at(item->data(Qt::UserRole).toInt());
        appName->setText(app.name);
        const QString comment = !app.comment.isEmpty() ? app.comment : app.genericName;
        appComment->setText(comment);
        appComment->setVisible(!comment.isEmpty());
        appCommand->setText(app.execRaw);
        const QString saved = settings.value(keyFor(app)).toString();
        const GpuSpec *gpu = findGpu(saved);
        if (gpu)
            lastChoice->setText(QStringLiteral("Última escolha: %1").arg(gpu->label));
        else
            lastChoice->setText(QStringLiteral("Ainda sem GPU escolhida para este app."));
    }

    void launchSelected(const GpuSpec &gpu)
    {
        const DesktopApp *app = selectedApp();
        if (!app)
            return;
        QString error;
        if (!launchApp(*app, gpu, &error)) {
            QMessageBox::warning(&window, QStringLiteral("Launcher de GPU"), error);
            return;
        }
        settings.setValue(keyFor(*app), gpu.key);
        settings.sync();
        updateSelection(list->currentItem());
    }
};

} // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("gpu-launcher"));
    app.setApplicationDisplayName(QStringLiteral("Launcher de GPU"));
    app.setDesktopFileName(QStringLiteral("gpu-launcher"));
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral("gpu-launcher"),
                                       QIcon::fromTheme(QStringLiteral("video-display"))));

    const QStringList arguments = app.arguments();
    const int gpuIdx = arguments.indexOf(QStringLiteral("--gpu"));
    const int desktopIdx = arguments.indexOf(QStringLiteral("--desktop"));
    const int listIdx = arguments.indexOf(QStringLiteral("--list"));

    const QVector<DesktopApp> apps = scanApps();

    if (listIdx >= 0) {
        QTextStream out(stdout);
        for (const DesktopApp &appEntry : apps)
            out << appEntry.id << '\t' << appEntry.name << '\n';
        return 0;
    }

    if (gpuIdx >= 0 && desktopIdx >= 0 && gpuIdx + 1 < arguments.size()
        && desktopIdx + 1 < arguments.size()) {
        const GpuSpec *gpu = findGpu(arguments.at(gpuIdx + 1));
        QString target = arguments.at(desktopIdx + 1);
        if (!gpu) {
            QTextStream(stderr) << "GPU inválida. Use rx5500 ou rx7600.\n";
            return 2;
        }
        const DesktopApp *found = nullptr;
        for (const DesktopApp &appEntry : apps) {
            if (appEntry.id.compare(target, Qt::CaseInsensitive) == 0
                || appEntry.id.compare(target + QStringLiteral(".desktop"), Qt::CaseInsensitive) == 0
                || appEntry.name.compare(target, Qt::CaseInsensitive) == 0) {
                found = &appEntry;
                break;
            }
        }
        if (!found) {
            QTextStream(stderr) << "Aplicativo não encontrado: " << target << '\n';
            return 3;
        }
        QString error;
        if (!launchApp(*found, *gpu, &error)) {
            QTextStream(stderr) << error << '\n';
            return 1;
        }
        return 0;
    }

    MainWindow window(apps);
    window.show();
    return app.exec();
}
