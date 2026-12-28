#include <QApplication>
#include <QClipboard>
#include <QComboBox>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFont>
#include <QHash>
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
#include <QSplitter>
#include <QTextBrowser>
#include <QTimer>
#include <QTreeWidget>
#include <QVBoxLayout>
#include <QVector>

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

        setWindowTitle(QStringLiteral("Pacotes Nix — nixpkgs / chaotic / flakes"));
        resize(1120, 720);
        setStyleSheet(QStringLiteral(R"(
            BrowserWindow { background-color: #141c21; color: #e6edf3; }
            QLabel { color: #cfdae2; }
            QLineEdit, QComboBox {
                background-color: #1c2a32;
                color: #e6edf3;
                border: 1px solid #3a4d59;
                border-radius: 8px;
                padding: 7px 10px;
                selection-background-color: #3d6f92;
            }
            QLineEdit:focus, QComboBox:focus { border-color: #7fb3d5; }
            QPushButton {
                background-color: #22343f;
                color: #e6edf3;
                border: 1px solid #3a4d59;
                border-radius: 8px;
                padding: 7px 12px;
            }
            QPushButton:hover { background-color: #2d4654; border-color: #5d7d8f; }
            QPushButton:disabled { color: #6f7e88; background-color: #1a242a; }
            QTreeWidget {
                background-color: #111a20;
                color: #e6edf3;
                border: 1px solid #2b3c47;
                border-radius: 8px;
                alternate-background-color: #142027;
            }
            QTreeWidget::item:selected { background-color: #2c536d; }
            QHeaderView::section {
                background-color: #1c2a32;
                color: #b8c8d3;
                border: 0;
                border-bottom: 1px solid #2b3c47;
                padding: 6px;
            }
            QTextBrowser {
                background-color: #111a20;
                color: #e6edf3;
                border: 1px solid #2b3c47;
                border-radius: 8px;
                padding: 10px;
            }
        )"));

        auto *rootLayout = new QVBoxLayout(this);
        rootLayout->setContentsMargins(12, 12, 12, 12);
        rootLayout->setSpacing(8);

        auto *searchRow = new QHBoxLayout();
        searchEdit = new QLineEdit(this);
        searchEdit->setPlaceholderText(QStringLiteral("Pesquisar pacotes (nome ou descrição)..."));
        searchEdit->setClearButtonEnabled(true);

        sourceFilter = new QComboBox(this);
        sourceFilter->addItem(QStringLiteral("Todas as fontes"), QStringLiteral("all"));
        sourceFilter->addItem(QStringLiteral("nixpkgs unstable"), QStringLiteral("nixpkgs"));
        sourceFilter->addItem(QStringLiteral("chaotic (Nyx)"), QStringLiteral("chaotic"));
        sourceFilter->addItem(QStringLiteral("flakes"), QStringLiteral("flakes"));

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
        results->header()->setSectionResizeMode(1, QHeaderView::ResizeToContents);
        results->header()->setSectionResizeMode(2, QHeaderView::ResizeToContents);

        auto *right = new QWidget(splitter);
        auto *rightLayout = new QVBoxLayout(right);
        rightLayout->setContentsMargins(0, 0, 0, 0);
        rightLayout->setSpacing(6);
        details = new QTextBrowser(right);
        details->setOpenExternalLinks(false);
        details->setPlainText(QStringLiteral("Digite para pesquisar pacotes do nixpkgs unstable, chaotic e flakes."));
        copyButton = new QPushButton(QStringLiteral("Copiar comandos"), right);
        copyButton->setEnabled(false);
        rightLayout->addWidget(details, 1);
        rightLayout->addWidget(copyButton);

        splitter->addWidget(results);
        splitter->addWidget(right);
        splitter->setStretchFactor(0, 3);
        splitter->setStretchFactor(1, 2);
        splitter->setSizes({ 620, 460 });
        rootLayout->addWidget(splitter, 1);

        statusLabel = new QLabel(QStringLiteral("Carregando índice..."), this);
        statusLabel->setWordWrap(true);
        rootLayout->addWidget(statusLabel);

        searchTimer = new QTimer(this);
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
            QApplication::clipboard()->setText(currentCommandsPlain);
            statusLabel->setText(QStringLiteral("Comandos copiados para a área de transferência."));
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

        QTimer::singleShot(0, this, [this]() { ensureIndex(); });
    }

private:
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
        entries.clear();
        sources.clear();
        loadedFingerprint = root.value(QStringLiteral("fingerprint")).toString();
        generatedAt = root.value(QStringLiteral("generated_at")).toString();

        const QJsonObject sourceObjects = root.value(QStringLiteral("sources")).toObject();
        for (auto it = sourceObjects.begin(); it != sourceObjects.end(); ++it) {
            sources.insert(it.key(), it.value().toObject());
        }

        const QJsonArray array = root.value(QStringLiteral("entries")).toArray();
        entries.reserve(array.size());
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
            entries.append(entry);
        }
        return true;
    }

    void ensureIndex()
    {
        const QString currentFingerprint = sha256File(repoDir + QStringLiteral("/flake.lock"));
        const bool loaded = loadIndex();
        if (!loaded || (loadedFingerprint != currentFingerprint && !currentFingerprint.isEmpty())) {
            startIndexer();
        } else {
            rebuildResults();
            statusLabel->setText(QStringLiteral("Índice carregado: %1 pacotes (%2 fontes)%3")
                                     .arg(entries.size())
                                     .arg(sources.size())
                                     .arg(generatedAt.isEmpty() ? QString() : QStringLiteral(" — gerado em ") + generatedAt));
        }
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
                statusLabel->setText(line);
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
        statusLabel->setText(QStringLiteral("Gerando índice de pacotes... (a primeira vez pode levar alguns minutos)"));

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
                    if (ok) {
                        loadIndex();
                        rebuildResults();
                        statusLabel->setText(QStringLiteral("Índice atualizado: %1 pacotes (%2 fontes)")
                                                 .arg(entries.size())
                                                 .arg(sources.size()));
                    } else {
                        statusLabel->setText(QStringLiteral("Falha ao gerar o índice: ") + lastIndexerLine);
                    }
                });
        connect(indexProc, &QProcess::errorOccurred, this,
                [this](QProcess::ProcessError error) {
                    if (error == QProcess::FailedToStart) {
                        statusLabel->setText(QStringLiteral("Falha ao iniciar o indexador."));
                        indexProc->deleteLater();
                        indexProc = nullptr;
                        refreshButton->setEnabled(true);
                    }
                });
        indexProc->start(QStringLiteral(NIX_PACKAGE_BROWSER_INDEXER),
                         { QStringLiteral("--repo"), repoDir,
                           QStringLiteral("--output"), indexPath });
    }

    bool sourceMatchesFilter(const QString &source) const
    {
        const QString filter = sourceFilter->currentData().toString();
        if (filter == QStringLiteral("all")) {
            return true;
        }
        if (filter == QStringLiteral("nixpkgs")) {
            return source == QStringLiteral("nixpkgs");
        }
        if (filter == QStringLiteral("chaotic")) {
            return source == QStringLiteral("chaotic");
        }
        if (filter == QStringLiteral("flakes")) {
            return source != QStringLiteral("nixpkgs") && source != QStringLiteral("chaotic");
        }
        return true;
    }

    void rebuildResults()
    {
        results->clear();
        const QString query = searchEdit->text().trimmed().toLower();
        QVector<int> primary;
        QVector<int> secondary;
        primary.reserve(300);
        secondary.reserve(300);

        for (int i = 0; i < entries.size(); ++i) {
            const PackageEntry &entry = entries.at(i);
            if (!sourceMatchesFilter(entry.source)) {
                continue;
            }
            if (query.isEmpty()) {
                if (primary.size() < 300) {
                    primary.append(i);
                }
                continue;
            }
            const QString nameHaystack = (entry.attr + QLatin1Char(' ') + entry.pname).toLower();
            if (nameHaystack.contains(query)) {
                if (primary.size() < 300) {
                    primary.append(i);
                }
            } else if (entry.description.toLower().contains(query)) {
                if (secondary.size() < 300 && secondary.size() < 300) {
                    secondary.append(i);
                }
            }
        }

        QVector<int> hits = primary;
        for (int index : secondary) {
            if (hits.size() >= 300) {
                break;
            }
            hits.append(index);
        }

        results->setUpdatesEnabled(false);
        for (int index : hits) {
            const PackageEntry &entry = entries.at(index);
            const QJsonObject info = sources.value(entry.source);
            const QString label = info.value(QStringLiteral("label")).toString(
                entry.source == QStringLiteral("nixpkgs") ? QStringLiteral("nixpkgs unstable")
                                                          : entry.source);
            auto *item = new QTreeWidgetItem(results);
            item->setText(0, entry.pname.isEmpty() ? entry.attr : entry.pname);
            item->setText(1, entry.version);
            item->setText(2, label);
            item->setData(0, Qt::UserRole, index);
            item->setToolTip(0, entry.attr);
        }
        results->setUpdatesEnabled(true);

        if (!hits.isEmpty()) {
            results->setCurrentItem(results->topLevelItem(0));
        } else {
            currentCommandsPlain.clear();
            copyButton->setEnabled(false);
            if (entries.isEmpty()) {
                details->setPlainText(QStringLiteral("Aguardando o índice de pacotes..."));
            } else {
                details->setPlainText(QStringLiteral("Nenhum pacote encontrado para essa busca."));
            }
        }
        if (query.isEmpty()) {
            statusLabel->setText(QStringLiteral("%1 pacotes indexados — digite para filtrar").arg(entries.size()));
        } else {
            statusLabel->setText(QStringLiteral("%1 resultado(s) para \"%2\" (mostrando até 300)")
                                     .arg(hits.size())
                                     .arg(searchEdit->text().trimmed()));
        }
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
        commands.append({ QStringLiteral("Testar sem instalar (nix shell)"),
                          QStringLiteral("nix shell %1#%2").arg(ref, entry.attr) });
        commands.append({ QStringLiteral("Instalar no perfil (nix profile)"),
                          QStringLiteral("nix profile add %1#%2").arg(ref, entry.attr) });

        if (kind == QStringLiteral("nixpkgs")) {
            commands.append({ QStringLiteral("nix-shell clássico"),
                              QStringLiteral("nix-shell -p %1")
                                  .arg(entry.pname.isEmpty() ? entry.attr : entry.pname) });
            commands.append({ QStringLiteral("No NixOS (environment.systemPackages)"),
                              QStringLiteral("pkgs.%1").arg(entry.attr) });
        } else if (kind == QStringLiteral("chaotic")) {
            commands.append({ QStringLiteral("No NixOS (overlay chaotic já ativo)"),
                              QStringLiteral("pkgs.%1").arg(entry.attr) });
        } else if (entry.source.startsWith(QStringLiteral("flake:"))) {
            const QString inputName = entry.source.mid(QStringLiteral("flake:").size());
            commands.append({ QStringLiteral("No NixOS (referenciando o input do flake)"),
                              QStringLiteral("inputs.%1.packages.x86_64-linux.%2").arg(inputName, entry.attr) });
        }

        currentCommandsPlain.clear();
        for (const Command &command : commands) {
            currentCommandsPlain += QStringLiteral("# %1\n%2\n\n").arg(command.title, command.code);
        }
        copyButton->setEnabled(true);

        QString html;
        html += QStringLiteral("<h2 style=\"margin:0 0 4px 0;\">%1 <span style=\"font-weight:normal;color:#9fb0bc;\">%2</span></h2>")
                    .arg(title.toHtmlEscaped(), entry.version.toHtmlEscaped());
        html += QStringLiteral("<p style=\"margin:4px 0;\"><b>Origem:</b> %1%2<br><b>Atributo:</b> <code>%3</code></p>")
                    .arg(label.toHtmlEscaped(),
                         rev.isEmpty()
                             ? QString()
                             : QStringLiteral(" <span style=\"color:#8fa3b0;\">(rev %1)</span>")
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
            html += QStringLiteral("<p style=\"margin:8px 0 2px 0;color:#b8c8d3;\">%1</p>"
                                   "<pre style=\"margin:0;background-color:#0b1217;padding:8px;\"><code>%2</code></pre>")
                        .arg(command.title.toHtmlEscaped(), command.code.toHtmlEscaped());
        }
        if (kind == QStringLiteral("chaotic")) {
            html += QStringLiteral("<p style=\"margin-top:10px;color:#8fa3b0;\">Dica: o overlay do chaotic já está ativo no teu NixOS; "
                                   "usar <code>pkgs.&lt;nome&gt;</code> direto em <code>environment.systemPackages</code> costuma ser o mais simples.</p>");
        }
        details->setHtml(html);
    }

    QString repoDir;
    QString cacheDir;
    QString indexPath;
    QString loadedFingerprint;
    QString generatedAt;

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
    QString currentCommandsPlain;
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
