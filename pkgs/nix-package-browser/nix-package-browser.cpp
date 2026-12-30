#include <QApplication>
#include <QClipboard>
#include <QCloseEvent>
#include <QComboBox>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QFont>
#include <QHash>
#include <QShortcut>
#include <QSignalBlocker>
#include <QRegularExpression>
#include <algorithm>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QLabel>
#include <QLineEdit>
#include <QProcess>
#include <QPushButton>
#include <QStandardPaths>
#include <QSplitter>
#include <QTextBrowser>
#include <QTimer>
#include <QTreeWidget>
#include <QVBoxLayout>
#include <QVector>

#include <QSettings>

#ifndef NIX_CONF_DIR
#define NIX_CONF_DIR "/home/Yuhw/nix-conf"
#endif

#ifndef NIX_PACKAGE_BROWSER_INDEXER
#define NIX_PACKAGE_BROWSER_INDEXER "/run/current-system/sw/bin/nix-package-browser-index"
#endif

namespace {

struct PackageEntry
{
    QString source;
    QString attr;
    QString pname;
    QString version;
    QString description;
    QString homepage;
    QString attrLower;
    QString nameLower;
    QString searchable;
};

QString sha256File(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return QString::fromLatin1(QCryptographicHash::hash(file.readAll(), QCryptographicHash::Sha256).toHex());
}

QString commandRefFor(const QJsonObject &sourceInfo, const QString &source, const QString &repoDir)
{
    QString ref = sourceInfo.value(QStringLiteral("command_ref")).toString();
    if (ref.isEmpty()) {
        if (source == QStringLiteral("nixpkgs")) {
            ref = QStringLiteral("nixpkgs");
        } else if (source == QStringLiteral("chaotic")) {
            ref = QStringLiteral("github:chaotic-cx/nyx/nyxpkgs-unstable");
        } else if (source == QStringLiteral("nix-conf")) {
            ref = QStringLiteral("path:") + repoDir;
        }
    }
    return ref;
}

class BrowserWindow : public QWidget
{
public:
    explicit BrowserWindow(QWidget *parent = nullptr)
        : QWidget(parent)
    {
        repoDir = QString::fromUtf8(qgetenv("NIX_PACKAGE_BROWSER_REPO"));
        if (repoDir.isEmpty()) {
            repoDir = QStringLiteral(NIX_CONF_DIR);
        }
        cacheDir = QDir::homePath() + QStringLiteral("/.cache/nix-package-browser");
        indexPath = cacheDir + QStringLiteral("/index.json");
        QDir().mkpath(cacheDir);

        setWindowTitle("Pacotes Nix");
        resize(1120, 720);
        setStyleSheet(R"(
            QLineEdit, QComboBox, QPushButton {
                background: palette(alternate-base); border: 1px solid palette(mid);
                border-radius: 14px; padding: 8px 12px;
            }
            QLineEdit:focus, QComboBox:focus { border: 1px solid palette(highlight); }
            QPushButton:hover, QPushButton#copy:enabled {
                background: palette(highlight); color: palette(highlighted-text);
            }
            QTreeWidget, QTextBrowser {
                background: palette(base); border: 1px solid palette(mid); border-radius: 13px;
                padding: 8px; alternate-background-color: palette(alternate-base);
            }
            QTreeWidget::item { padding: 5px 3px; }
            QTreeWidget::item:selected { background: palette(highlight); color: palette(highlighted-text); }
            QHeaderView::section { background: palette(alternate-base); border: 0; padding: 7px; }
            QLabel#title { font-size: 22px; font-weight: 600; }
        )");

        auto *rootLayout = new QVBoxLayout(this);
        rootLayout->setContentsMargins(18, 18, 18, 18);
        rootLayout->setSpacing(12);
        auto *heading = new QHBoxLayout;
        auto *title = new QLabel("Pacotes Nix");
        title->setObjectName("title");
        heading->addWidget(title);
        indexStatus = new QLabel("Carregando índice…");
        indexStatus->setTextFormat(Qt::PlainText);
        indexStatus->setWordWrap(true);
        indexStatus->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
        heading->addWidget(indexStatus, 1);
        rootLayout->addLayout(heading);

        auto *searchRow = new QHBoxLayout();
        searchEdit = new QLineEdit(this);
        searchEdit->setPlaceholderText(QStringLiteral("Nome, atributo ou palavras da descrição  ·  Ctrl+F"));
        searchEdit->setClearButtonEnabled(true);

        sourceFilter = new QComboBox(this);
        sourceFilter->addItem(QStringLiteral("Todas as fontes"), QStringLiteral("all"));
        refreshButton = new QPushButton(QStringLiteral("Atualizar índice"), this);
        searchRow->addWidget(searchEdit, 1);
        searchRow->addWidget(sourceFilter);
        searchRow->addWidget(refreshButton);
        rootLayout->addLayout(searchRow);

        auto *splitter = new QSplitter(this);
        results = new QTreeWidget(splitter);
        results->setColumnCount(3);
        results->setHeaderLabels({ QStringLiteral("Pacote"), QStringLiteral("Versão"), QStringLiteral("Origem") });
        results->setRootIsDecorated(false);
        results->setAlternatingRowColors(true);
        results->setUniformRowHeights(true);
        results->header()->setSectionResizeMode(0, QHeaderView::Stretch);
        results->header()->setSectionResizeMode(1, QHeaderView::Interactive);
        results->setColumnWidth(1, 115);
        results->header()->setStretchLastSection(false);
        results->header()->setSectionResizeMode(2, QHeaderView::ResizeToContents);

        auto *right = new QWidget(splitter);
        auto *rightLayout = new QVBoxLayout(right);
        rightLayout->setContentsMargins(0, 0, 0, 0);
        rightLayout->setSpacing(6);
        details = new QTextBrowser(right);
        details->setOpenExternalLinks(false);
        details->setPlainText(QStringLiteral("Digite para pesquisar pacotes do nixpkgs unstable, chaotic e flakes."));
        commandChoice = new QComboBox(right);
        copyButton = new QPushButton("Copiar", right);
        copyButton->setObjectName("copy");
        copyButton->setEnabled(false);
        rightLayout->addWidget(details, 1);
        auto *copyRow = new QHBoxLayout;
        copyRow->addWidget(commandChoice, 1);
        copyRow->addWidget(copyButton);
        rightLayout->addLayout(copyRow);

        splitter->addWidget(results);
        splitter->addWidget(right);
        splitter->setStretchFactor(0, 3);
        splitter->setStretchFactor(1, 2);
        splitter->setSizes({ 620, 460 });
        rootLayout->addWidget(splitter, 1);

        statusLabel = new QLabel(QStringLiteral("Carregando índice..."), this);
        statusLabel->setWordWrap(true);
        auto *footer = new QHBoxLayout;
        statusLabel->setTextFormat(Qt::PlainText);
        footer->addWidget(statusLabel, 1);
        previous = new QPushButton("Anterior");
        next = new QPushButton("Próxima");
        previous->setEnabled(false);
        next->setEnabled(false);
        footer->addWidget(previous);
        footer->addWidget(next);
        rootLayout->addLayout(footer);
        connect(previous, &QPushButton::clicked, this, [this]() { showPage(offset - pageSize); });
        connect(next, &QPushButton::clicked, this, [this]() { showPage(offset + pageSize); });
        new QShortcut(QKeySequence::Find, this, [this]() { searchEdit->setFocus(); searchEdit->selectAll(); });
        searchTimer = new QTimer(this);
        connect(searchEdit, &QLineEdit::returnPressed, this, [this]() {
            searchTimer->stop();
            rebuildResults();
            if (!hits.isEmpty()) results->setFocus();
        });

        searchTimer->setSingleShot(true);
        searchTimer->setInterval(160);
        connect(searchTimer, &QTimer::timeout, this, [this]() { rebuildResults(); });
        connect(searchEdit, &QLineEdit::textChanged, this, [this]() { searchTimer->start(); });
        connect(sourceFilter, &QComboBox::currentIndexChanged, this, [this]() { rebuildResults(); });
        connect(refreshButton, &QPushButton::clicked, this, [this]() {
            if (!indexProc) {
                startIndexer();
            }
        });
        connect(copyButton, &QPushButton::clicked, this, [this]() {
            QApplication::clipboard()->setText(commandChoice->currentData().toString());
            statusLabel->setText(QStringLiteral("Copiado: %1").arg(commandChoice->currentText()));
        });
        connect(results, &QTreeWidget::currentItemChanged, this, [this](QTreeWidgetItem *item, QTreeWidgetItem *) {
            if (!item) {
                return;
            }
            const int index = item->data(0, Qt::UserRole).toInt();
            if (index >= 0 && index < entries.size()) {
                showEntry(index);
            }
        });

        if (qEnvironmentVariable("XDG_CURRENT_DESKTOP").contains(QStringLiteral("umbriel"), Qt::CaseInsensitive)) {
            const QString configDir = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                                      + QStringLiteral("/umbriel");
            paletteWatcher = new QFileSystemWatcher(this);
            paletteReload = new QTimer(this);
            paletteReload->setSingleShot(true);
            paletteReload->setInterval(180);
            connect(paletteReload, &QTimer::timeout, this, [this]() { reloadPalette(); });
            connect(paletteWatcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &) {
                paletteReload->start();
            });
            connect(paletteWatcher, &QFileSystemWatcher::fileChanged, this, [this](const QString &) {
                paletteReload->start();
            });
            if (QDir(configDir).exists()) paletteWatcher->addPath(configDir);
            const QString palettePath = configDir + QStringLiteral("/qt-palette.ini");
            if (QFileInfo::exists(palettePath)) paletteWatcher->addPath(palettePath);
            reloadPalette();
        }

        QTimer::singleShot(0, this, [this]() { ensureIndex(); });
    }

private:
    void closeEvent(QCloseEvent *event) override
    {
        // Deixa a escrita atômica do índice terminar mesmo ao fechar a janela.
        if (indexProc) {
            hide();
            connect(indexProc, &QProcess::finished, qApp, &QApplication::quit);
            connect(indexProc, &QProcess::errorOccurred, qApp, &QApplication::quit);
            event->ignore();
            return;
        }
        QWidget::closeEvent(event);
    }

    bool loadIndex()
    {
        QFile file(indexPath);
        if (!file.open(QIODevice::ReadOnly)) {
            return false;
        }
        QJsonParseError parseError;
        const QJsonDocument doc = QJsonDocument::fromJson(file.readAll(), &parseError);
        if (parseError.error != QJsonParseError::NoError || !doc.isObject()) {
            return false;
        }
        const QJsonObject root = doc.object();
        QVector<PackageEntry> loaded;
        QHash<QString, QJsonObject> available;
        if (root.value("repo").toString() != repoDir) return false;


        const QJsonObject sourceObjects = root.value(QStringLiteral("sources")).toObject();
        for (auto it = sourceObjects.begin(); it != sourceObjects.end(); ++it) {
            if (it.value().toObject().value("count").toInt() > 0) available.insert(it.key(), it.value().toObject());
        }

        const QJsonArray array = root.value(QStringLiteral("entries")).toArray();
        loaded.reserve(array.size());
        for (const QJsonValue &value : array) {
            const QJsonObject object = value.toObject();
            PackageEntry entry;
            entry.source = object.value(QStringLiteral("source")).toString();
            entry.attr = object.value(QStringLiteral("attr")).toString();
            entry.pname = object.value(QStringLiteral("pname")).toString();
            entry.version = object.value(QStringLiteral("version")).toString();
            entry.description = object.value(QStringLiteral("description")).toString();
            entry.homepage = object.value(QStringLiteral("homepage")).toString();
            if (entry.attr.isEmpty()) {
                continue;
            }
            if (!available.contains(entry.source)) continue;
            entry.attrLower = entry.attr.toLower();
            entry.nameLower = entry.pname.toLower();
            entry.searchable = entry.attrLower + ' ' + entry.nameLower + ' ' + entry.description.toLower();
            loaded.append(std::move(entry));
        }
        if (loaded.isEmpty()) return false;
        entries.swap(loaded);
        sources.swap(available);
        loadedFingerprint = root.value("fingerprint").toString();
        generatedAt = root.value("generated_at").toString().left(16).replace('T', ' ');
        const auto old = sourceFilter->currentData();
        QSignalBlocker block(sourceFilter);
        sourceFilter->clear();
        sourceFilter->addItem("Todas as fontes", "all");
        auto names = sources.keys();
        names.sort();
        for (const auto &id : names) sourceFilter->addItem(sources[id].value("label").toString(id), id);
        sourceFilter->setCurrentIndex(qMax(0, sourceFilter->findData(old)));
        QStringList warnings;
        for (const auto &warning : root.value("warnings").toArray()) warnings << warning.toString();
        QString summary = QString("%1 pacotes  ·  %2 fontes  ·  %3").arg(entries.size()).arg(sources.size()).arg(generatedAt);
        if (!warnings.isEmpty()) summary += "  ·  Falha em: " + warnings.join(", ");
        indexStatus->setText(summary);
        indexStatus->setToolTip(summary);
        return true;
    }

    void ensureIndex()
    {
        const QString currentFingerprint = sha256File(repoDir + QStringLiteral("/flake.lock"));
        const bool loaded = loadIndex();
        if (loaded) rebuildResults();
        if (!loaded || (loadedFingerprint != currentFingerprint && !currentFingerprint.isEmpty())) startIndexer();
    }

    void processIndexerStderr()
    {
        if (!indexProc) {
            return;
        }
        stderrBuffer += QString::fromUtf8(indexProc->readAllStandardError());
        int newline = stderrBuffer.indexOf(QLatin1Char('\n'));
        while (newline >= 0) {
            const QString line = stderrBuffer.left(newline).trimmed();
            stderrBuffer.remove(0, newline + 1);
            if (!line.isEmpty()) {
                lastIndexerLine = line;
                indexStatus->setText(line.left(180));
            }
            newline = stderrBuffer.indexOf(QLatin1Char('\n'));
        }
    }

    void startIndexer()
    {
        if (indexProc) {
            return;
        }
        refreshButton->setEnabled(false);
        lastIndexerLine.clear();
        stderrBuffer.clear();
        indexStatus->setText(QStringLiteral("Gerando índice de pacotes... (a primeira vez pode levar alguns minutos)"));

        indexProc = new QProcess(this);
        indexProc->setProcessChannelMode(QProcess::SeparateChannels);
        connect(indexProc, &QProcess::readyReadStandardError, this, [this]() { processIndexerStderr(); });
        connect(indexProc, &QProcess::finished, this,
                [this](int exitCode, QProcess::ExitStatus exitStatus) {
                    processIndexerStderr();
                    const bool ok = exitStatus == QProcess::NormalExit && exitCode == 0;
                    indexProc->deleteLater();
                    indexProc = nullptr;
                    refreshButton->setEnabled(true);
                    if (ok && loadIndex()) {
                        rebuildResults();
                    } else {
                        const QString reason = ok ? "Índice inválido" : lastIndexerLine;
                        indexStatus->setText((entries.isEmpty() ? "Falha: " : "Usando índice anterior. Falha: ") + reason.left(160));
                        indexStatus->setToolTip(reason);
                    }
                });
        connect(indexProc, &QProcess::errorOccurred, this,
                [this](QProcess::ProcessError error) {
                    if (error == QProcess::FailedToStart) {
                        indexStatus->setText(QStringLiteral("Falha ao iniciar o indexador."));
                        indexProc->deleteLater();
                        indexProc = nullptr;
                        refreshButton->setEnabled(true);
                    }
                });
        indexProc->start(QStringLiteral(NIX_PACKAGE_BROWSER_INDEXER),
                         { QStringLiteral("--repo"), repoDir,
                           QStringLiteral("--output"), indexPath });
    }

    void rebuildResults()
    {
        const QString source = sourceFilter->currentData().toString();
        QString query = searchEdit->text().simplified().toLower();
        if (query.startsWith("pkgs.")) query.remove(0, 5);
        if (query.startsWith("nixpkgs#")) query.remove(0, 8);
        const auto words = query.split(' ', Qt::SkipEmptyParts);
        QVector<int> ranked[6];
        for (int i = 0; i < entries.size(); ++i) {
            const auto &e = entries.at(i);
            if (source != "all" && e.source != source) continue;
            if (!std::all_of(words.begin(), words.end(), [&](const auto &w) { return e.searchable.contains(w); })) continue;
            int rank = 5;
            if (query.isEmpty()) rank = 0;
            else if (e.attrLower == query) rank = 0;
            else if (e.nameLower == query) rank = 1;
            else if (e.attrLower.startsWith(query) || e.nameLower.startsWith(query)) rank = 2;
            else if (e.attrLower.contains(query) || e.nameLower.contains(query)) rank = 3;
            else if (std::all_of(words.begin(), words.end(), [&](const auto &w) {
                return e.attrLower.contains(w) || e.nameLower.contains(w);
            })) rank = 4;
            ranked[rank].append(i);
        }
        hits.clear();
        for (const auto &bucket : ranked) hits += bucket;
        showPage(0);
    }

    void showPage(int start)
    {
        offset = qMax(0, start);
        const int end = qMin(offset + pageSize, int(hits.size()));
        previous->setEnabled(offset > 0);
        next->setEnabled(end < hits.size());
        results->setUpdatesEnabled(false);
        results->clear();
        for (int row = offset; row < end; ++row) {
            const int index = hits.at(row);
            const auto &entry = entries.at(index);
            const QJsonObject info = sources.value(entry.source);
            const QString label = info.value(QStringLiteral("label")).toString(
                entry.source == QStringLiteral("nixpkgs") ? QStringLiteral("nixpkgs unstable")
                                                          : entry.source);
            auto *item = new QTreeWidgetItem(results);
            item->setText(0, entry.attr);
            item->setText(1, entry.version);
            item->setText(2, label);
            item->setData(0, Qt::UserRole, index);
            item->setToolTip(0, (entry.pname + " — " + entry.description).toHtmlEscaped());
        }
        results->setUpdatesEnabled(true);

        if (!hits.isEmpty()) {
            results->setCurrentItem(results->topLevelItem(0));
        } else {
            commandChoice->clear();
            copyButton->setEnabled(false);
            if (entries.isEmpty()) {
                details->setPlainText(QStringLiteral("Aguardando o índice de pacotes..."));
            } else {
                details->setPlainText(QStringLiteral("Nenhum pacote encontrado para essa busca."));
            }
        }
        statusLabel->setText(hits.isEmpty() ? "Nenhum resultado" :
            QString("%1–%2 de %3 resultados").arg(offset + 1).arg(end).arg(hits.size()));
    }

    void showEntry(int index)
    {
        const PackageEntry &entry = entries.at(index);
        const QJsonObject info = sources.value(entry.source);
        const QString label = info.value(QStringLiteral("label")).toString(
            entry.source == QStringLiteral("nixpkgs") ? QStringLiteral("nixpkgs unstable") : entry.source);
        const QString kind = info.value(QStringLiteral("kind")).toString(
            entry.source == QStringLiteral("nixpkgs") ? QStringLiteral("nixpkgs")
            : entry.source == QStringLiteral("chaotic") ? QStringLiteral("chaotic")
                                                        : QStringLiteral("flake"));
        const QString rev = info.value(QStringLiteral("rev")).toString();
        const QString ref = commandRefFor(info, entry.source, repoDir);
        const QString title = entry.pname.isEmpty() ? entry.attr : entry.pname;

        struct Command {
            QString title;
            QString code;
        };
        QVector<Command> commands;
        auto quote = [](QString arg) {
            static const QRegularExpression simple("^[a-zA-Z0-9_:/#.+@=-]+$");
            if (simple.match(arg).hasMatch()) return arg;
            return "'" + arg.replace("'", "'\\''") + "'";
        };
        auto attrPath = entry.attr.split('.');
        static const QRegularExpression identifier("^[a-zA-Z_][a-zA-Z0-9_'-]*$");
        for (auto &part : attrPath) {
            if (!identifier.match(part).hasMatch()) {
                part.replace("\\", "\\\\").replace("\"", "\\\"").replace("${", "\\${");
                part = "\"" + part + "\"";
            }
        }
        const auto nixAttr = attrPath.join('.');
        const auto installable = quote(ref + "#" + entry.attr);
        commands.append({ QStringLiteral("Testar sem instalar (nix shell)"),
                          QStringLiteral("nix shell %1").arg(installable) });
        commands.append({ QStringLiteral("Instalar no perfil (nix profile)"),
                          QStringLiteral("nix profile add %1").arg(installable) });

        if (kind == QStringLiteral("nixpkgs")) {
            commands.append({ QStringLiteral("nix-shell clássico"),
                              QStringLiteral("nix-shell -p %1")
                                  .arg(quote(nixAttr)) });
            commands.append({ QStringLiteral("No NixOS (environment.systemPackages)"),
                              QStringLiteral("pkgs.%1").arg(nixAttr) });
        } else if (kind == QStringLiteral("chaotic")) {
            commands.append({ QStringLiteral("No NixOS (overlay chaotic já ativo)"),
                              QStringLiteral("pkgs.%1").arg(nixAttr) });
        } else if (entry.source.startsWith(QStringLiteral("flake:"))) {
            const QString inputName = entry.source.mid(QStringLiteral("flake:").size());
            commands.append({ QStringLiteral("No NixOS (referenciando o input do flake)"),
                              QStringLiteral("inputs.%1.packages.x86_64-linux.%2").arg(inputName, nixAttr) });
        }

        const QString choice = commandChoice->currentText();
        commandChoice->clear();
        commandChoice->addItem("Atributo", entry.attr);
        for (const auto &command : commands) commandChoice->addItem(command.title, command.code);
        commandChoice->setCurrentIndex(qMax(0, commandChoice->findText(choice)));
        copyButton->setEnabled(true);

        QString html;
        html += QStringLiteral("<h2 style=\"margin:0 0 4px 0;\">%1 <span style=\"font-weight:normal;\">%2</span></h2>")
                    .arg(title.toHtmlEscaped(), entry.version.toHtmlEscaped());
        html += QStringLiteral("<p style=\"margin:4px 0;\"><b>Origem:</b> %1%2<br><b>Atributo:</b> <code>%3</code></p>")
                    .arg(label.toHtmlEscaped(),
                         rev.isEmpty()
                             ? QString()
                              : QStringLiteral(" (rev %1)")
                                   .arg(rev.left(12).toHtmlEscaped()),
                         entry.attr.toHtmlEscaped());
        if (!entry.homepage.isEmpty()) {
            html += QStringLiteral("<p style=\"margin:4px 0;\"><b>Homepage:</b> %1</p>")
                        .arg(entry.homepage.toHtmlEscaped());
        }
        if (!entry.description.isEmpty()) {
            html += QStringLiteral("<p style=\"margin:8px 0;\">%1</p>").arg(entry.description.toHtmlEscaped());
        }
        html += QStringLiteral("<h3 style=\"margin:14px 0 4px 0;\">Comandos</h3>");
        for (const Command &command : commands) {
            html += QStringLiteral("<p style=\"margin:10px 0 3px 0;\"><b>%1</b></p>"
                                   "<p style=\"margin:0 0 8px 0;\"><code>%2</code></p>")
                        .arg(command.title.toHtmlEscaped(), command.code.toHtmlEscaped());
        }
        if (kind == QStringLiteral("chaotic")) {
            html += QStringLiteral("<p style=\"margin-top:10px;\">Dica: o overlay do chaotic já está ativo no teu NixOS; "
                                   "usar <code>pkgs.&lt;nome&gt;</code> direto em <code>environment.systemPackages</code> costuma ser o mais simples.</p>");
        }
        details->setHtml(html);
    }

    void reloadPalette()
    {
        if (!qEnvironmentVariable("XDG_CURRENT_DESKTOP").contains(QStringLiteral("umbriel"), Qt::CaseInsensitive))
            return;
        const QString palettePath = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                                    + QStringLiteral("/umbriel/qt-palette.ini");
        if (paletteWatcher && QFileInfo::exists(palettePath)
            && !paletteWatcher->files().contains(palettePath))
            paletteWatcher->addPath(palettePath);
        QSettings config(palettePath, QSettings::IniFormat);
        QPalette palette = QApplication::palette();
        auto setColor = [&config, &palette](const QString &group, const QString &key,
                                            QPalette::ColorRole role) {
            config.beginGroup(group);
            const QColor color(config.value(key).toString());
            config.endGroup();
            if (color.isValid()) palette.setColor(role, color);
        };
        setColor(QStringLiteral("Colors:Window"), QStringLiteral("BackgroundNormal"), QPalette::Window);
        setColor(QStringLiteral("Colors:Window"), QStringLiteral("ForegroundNormal"), QPalette::WindowText);
        setColor(QStringLiteral("Colors:View"), QStringLiteral("BackgroundNormal"), QPalette::Base);
        setColor(QStringLiteral("Colors:View"), QStringLiteral("BackgroundAlternate"), QPalette::AlternateBase);
        setColor(QStringLiteral("Colors:View"), QStringLiteral("ForegroundNormal"), QPalette::Text);
        QColor placeholder = palette.color(QPalette::Text);
        placeholder.setAlpha(180);
        palette.setColor(QPalette::PlaceholderText, placeholder);
        setColor(QStringLiteral("Colors:Button"), QStringLiteral("BackgroundNormal"), QPalette::Button);
        setColor(QStringLiteral("Colors:Button"), QStringLiteral("ForegroundNormal"), QPalette::ButtonText);
        setColor(QStringLiteral("Colors:Selection"), QStringLiteral("BackgroundNormal"), QPalette::Highlight);
        setColor(QStringLiteral("Colors:Selection"), QStringLiteral("BackgroundNormal"), QPalette::Accent);
        setColor(QStringLiteral("Colors:Selection"), QStringLiteral("ForegroundNormal"), QPalette::HighlightedText);
        QApplication::setPalette(palette);
        const QString css = styleSheet();
        setStyleSheet(QString());
        setStyleSheet(css);
    }

    QString repoDir;
    QString cacheDir;
    QString indexPath;
    QString loadedFingerprint;
    QString generatedAt;
    QFileSystemWatcher *paletteWatcher = nullptr;
    QTimer *paletteReload = nullptr;

    QVector<PackageEntry> entries;
    QHash<QString, QJsonObject> sources;

    QLineEdit *searchEdit = nullptr;
    QComboBox *sourceFilter = nullptr;
    QPushButton *refreshButton = nullptr;
    QTreeWidget *results = nullptr;
    QTextBrowser *details = nullptr;
    QPushButton *copyButton = nullptr;
    QLabel *statusLabel = nullptr;
    QTimer *searchTimer = nullptr;

    QProcess *indexProc = nullptr;
    QString stderrBuffer;
    QString lastIndexerLine;
    QComboBox *commandChoice;
    QLabel *indexStatus;
    QPushButton *previous, *next;
    QVector<int> hits;
    static constexpr int pageSize = 100;
    int offset = 0;
};

} // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("nix-package-browser"));
    app.setApplicationDisplayName(QStringLiteral("Pacotes Nix"));
    app.setDesktopFileName(QStringLiteral("nix-package-browser"));

    BrowserWindow window;
    window.show();
    return app.exec();
}
