#include <QAction>
#include <QApplication>
#include <QDateTime>
#include <QDialog>
#include <QClipboard>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QMessageBox>
#include <QProgressBar>
#include <QPushButton>
#include <QTabWidget>
#include <QWindow>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QFontDatabase>
#include <QIcon>
#include <QLabel>
#include <QMenu>
#include <QPainter>
#include <QPlainTextEdit>
#include <QScrollBar>
#include <QProcess>
#include <QStandardPaths>
#include <QSystemTrayIcon>
#include <QTemporaryDir>
#include <QTextStream>
#include <QTimer>
#include <QVBoxLayout>

#include <QSettings>

#ifndef NIX_CONF_DIR
#define NIX_CONF_DIR "/home/Yuhw/nix-conf"
#endif

#ifndef NIX_UPDATER_ICON_DIR
#define NIX_UPDATER_ICON_DIR "/run/current-system/sw/share/nix-updater"
#endif

namespace {

const QString kNixBin = QStringLiteral("/run/current-system/sw/bin/nix");
const QString kPkexecBin = QStringLiteral("/run/wrappers/bin/pkexec");
const QString kNixosRebuild = QStringLiteral("/run/current-system/sw/bin/nixos-rebuild");

QByteArray readFileBytes(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return file.readAll();
}

QIcon loadTrayIcon(const QString &fileName, const QString &fallbackThemeName)
{
    const QString path = QStringLiteral(NIX_UPDATER_ICON_DIR "/") + fileName;
    if (QFileInfo::exists(path)) {
        QIcon icon(path);
        if (!icon.isNull()) {
            return icon;
        }
    }
    QIcon themeIcon = QIcon::fromTheme(fallbackThemeName);
    if (!themeIcon.isNull()) {
        return themeIcon;
    }
    QPixmap pixmap(64, 64);
    pixmap.fill(Qt::transparent);
    QPainter painter(&pixmap);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setBrush(QColor(0x3b, 0x6e, 0xa5));
    painter.setPen(Qt::NoPen);
    painter.drawEllipse(4, 4, 56, 56);
    painter.setPen(QPen(Qt::white, 5, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    painter.drawLine(32, 16, 32, 40);
    painter.drawLine(22, 31, 32, 41);
    painter.drawLine(42, 31, 32, 41);
    painter.drawLine(18, 48, 46, 48);
    painter.end();
    return QIcon(pixmap);
}

class UpdaterTray : public QObject
{
public:
    explicit UpdaterTray(QObject *parent = nullptr)
        : QObject(parent)
    {
        repoDir = QString::fromUtf8(qgetenv("NIX_UPDATER_REPO"));
        if (repoDir.isEmpty()) {
            repoDir = QStringLiteral(NIX_CONF_DIR);
        }

        stateDir = QDir::homePath() + QStringLiteral("/.local/state/nix-updater-tray");
        QDir().mkpath(stateDir);
        logPath = stateDir + QStringLiteral("/last.log");

        iconIdle = loadTrayIcon(QStringLiteral("nix-updater-tray.svg"),
                                QStringLiteral("system-software-update"));
        iconUpdate = loadTrayIcon(QStringLiteral("nix-updater-tray-update.svg"),
                                  QStringLiteral("software-update-available"));

        tray = new QSystemTrayIcon(iconIdle, this);
        tray->setToolTip(QStringLiteral("Atualizador do sistema — verificando..."));

        menu = new QMenu();
        statusAction = menu->addAction(QStringLiteral("Verificando atualizações..."));
        statusAction->setEnabled(false);
        menu->addSeparator();
        menu->addAction("Abrir atualizador", this, &UpdaterTray::openWindow);
        checkAction = menu->addAction("Verificar atualizações", this, &UpdaterTray::checkForUpdates);
        menu->addSeparator();
        quitAction = menu->addAction("Sair", qApp, &QApplication::quit);
        connect(tray, &QSystemTrayIcon::activated, this, [this](auto reason) {
            if (reason == QSystemTrayIcon::Trigger || reason == QSystemTrayIcon::DoubleClick)
                openWindow();
        });
        buildWindow();
        tray->setContextMenu(menu);
        tray->show();

        if (qEnvironmentVariable("XDG_CURRENT_DESKTOP").contains(QStringLiteral("umbriel"), Qt::CaseInsensitive)) {
            const QString configDir = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                                      + QStringLiteral("/umbriel");
            paletteWatcher = new QFileSystemWatcher(this);
            paletteReload = new QTimer(this);
            paletteReload->setSingleShot(true);
            paletteReload->setInterval(180);
            connect(paletteReload, &QTimer::timeout, this, &UpdaterTray::reloadPalette);
            const QString palettePath = configDir + QStringLiteral("/qt-palette.ini");
            connect(paletteWatcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &) {
                paletteReload->start();
            });
            connect(paletteWatcher, &QFileSystemWatcher::fileChanged, this, [this](const QString &) {
                paletteReload->start();
            });
            if (QDir(configDir).exists()) paletteWatcher->addPath(configDir);
            if (QFileInfo::exists(palettePath)) paletteWatcher->addPath(palettePath);
            reloadPalette();
        }

        timer = new QTimer(this);
        timer->setInterval(6 * 60 * 60 * 1000);
        connect(timer, &QTimer::timeout, this, &UpdaterTray::checkForUpdates);
        timer->start();

        progressTick = new QTimer(this);
        progressTick->setInterval(1000);
        connect(progressTick, &QTimer::timeout, this, &UpdaterTray::tickUpdateStatus);

        QTimer::singleShot(1000, this, &UpdaterTray::checkForUpdates);
    }

    ~UpdaterTray() override
    {
        if (checkProc) {
            checkProc->disconnect(this);
            checkProc->kill();
            checkProc->waitForFinished();
        }
        delete checkDir;
        delete menu;
    }

    void openWindow()
    {
        dialog.showNormal();
        dialog.raise();
        dialog.activateWindow();
        if (dialog.windowHandle()) dialog.windowHandle()->requestActivate();
        refreshLogView();
    }

private:
    enum class Busy {
        Idle,
        Checking,
        Updating,
    };

    void appendLog(const QString &text)
    {
        QFile file(logPath);
        if (!file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text)) {
            return;
        }
        QTextStream stream(&file);
        stream << text;
        if (!text.endsWith(QLatin1Char('\n'))) {
            stream << '\n';
        }
    }

    void setBusy(Busy state)
    {
        busy = state;
        const bool idle = state == Busy::Idle;
        apply->setEnabled(idle);
        check->setEnabled(idle);
        checkAction->setEnabled(idle);
        rebuild->setEnabled(idle);
        quitAction->setEnabled(state != Busy::Updating);
        progress->setVisible(!idle);
    }

    void setStatus(const QString &text, const QString &toolTip)
    {
        statusAction->setText(text);
        headline->setText(text);
        tray->setToolTip(toolTip);
    }

    void notify(const QString &title, const QString &body, const QString &iconFile, int timeoutMs)
    {
        const QString notifySend = QStringLiteral("/run/current-system/sw/bin/notify-send");
        if (QFileInfo::exists(notifySend)) {
            QStringList args = {
                QStringLiteral("-a"),
                QStringLiteral("Atualizador do sistema"),
                QStringLiteral("-t"),
                QString::number(timeoutMs),
            };
            const QString iconPath = QStringLiteral(NIX_UPDATER_ICON_DIR "/") + iconFile;
            if (QFileInfo::exists(iconPath)) {
                args << QStringLiteral("-i") << iconPath;
            }
            args << title << body;
            QProcess::startDetached(notifySend, args);
        } else {
            tray->showMessage(title, body, QSystemTrayIcon::Information, timeoutMs);
        }
    }

    void tickUpdateStatus()
    {
        if (busy != Busy::Updating) {
            return;
        }
        const qint64 secs = updateStart.secsTo(QDateTime::currentDateTime());
        const qint64 minutes = secs / 60;
        const qint64 seconds = secs % 60;
        const QString elapsed = QStringLiteral("%1:%2")
                                    .arg(minutes)
                                    .arg(seconds, 2, 10, QLatin1Char('0'));
        const QString text = QStringLiteral("%1 (%2)").arg(updateStage, elapsed);
        statusAction->setText(text);
        headline->setText(text);
        tray->setToolTip(QStringLiteral("Atualizador do sistema — %1").arg(text));
    }

    void refreshLogView()
    {
        if (!dialog.isVisible()) {
            return;
        }
        QFile file(logPath);
        QString text;
        if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
            file.seek(qMax<qint64>(0, file.size() - 512 * 1024));
            const auto data = file.readAll();
            text = QString::fromUtf8(data);
        } else {
            text = QStringLiteral("Nenhum log ainda.");
        }
        if (logView->toPlainText() != text) {
            auto *bar = logView->verticalScrollBar();
            const int position = bar->value();
            const bool follow = position >= bar->maximum() - 2;
            logView->setPlainText(text);
            bar->setValue(follow ? bar->maximum() : position);
        }
    }

    void finishCheck(bool ok, bool changed)
    {
        if (checkProc) {
            const auto output = QString::fromUtf8(checkProc->readAllStandardOutput()).trimmed();
            if (!output.isEmpty()) report->appendPlainText(output);
            checkProc->deleteLater();
            checkProc = nullptr;
        }
        if (checkDir) {
            delete checkDir;
            checkDir = nullptr;
        }

        setBusy(Busy::Idle);
        checked->setText("Última verificação: " + QDateTime::currentDateTime().toString("dd/MM/yyyy · HH:mm"));
        if (!ok) {
            report->appendPlainText("Falha na consulta. Confira a rede e os arquivos flake.nix e flake.lock.");
            setStatus(QStringLiteral("Falha ao verificar atualizações"),
                      QStringLiteral("Atualizador do sistema — falha ao verificar"));
            return;
        }

        if (!changed) report->appendPlainText("Nenhuma nova revisão disponível.\nUse Rebuild para aplicar alterações locais.");
        if (changed) {
            tray->setIcon(iconUpdate);
            setStatus(QStringLiteral("Atualizações disponíveis"),
                      QStringLiteral("Atualizações disponíveis — clique para abrir"));
            if (!notifiedUpdate && tray->isVisible()) {
                notify(QStringLiteral("Atualizações disponíveis"),
                       QStringLiteral("Clique no ícone da bandeja para revisar as alterações."),
                       QStringLiteral("nix-updater-tray-update.svg"),
                       6000);
                notifiedUpdate = true;
            }
        } else {
            tray->setIcon(iconIdle);
            setStatus(QStringLiteral("Flake atualizado"),
                      QStringLiteral("Nenhum input novo — clique para abrir"));
            notifiedUpdate = false;
        }
    }

    void listInputs(const QJsonDocument &before, const QJsonDocument &after)
    {
        const auto nodes = before.object().value("nodes").toObject();
        const auto updated = after.object().value("nodes").toObject();
        auto revision = [](const QJsonObject &node) {
            const auto locked = node.value("locked").toObject();
            return locked.value("rev").toString(locked.value("narHash").toString()).left(12);
        };
        const auto root = before.object().value("root").toString("root");
        const auto inputs = nodes.value(root).toObject().value("inputs").toObject();
        QStringList lines;
        for (auto it = inputs.begin(); it != inputs.end(); ++it) {
            if (!it.value().isString()) continue;
            const auto id = it.value().toString();
            const auto oldRev = revision(nodes.value(id).toObject());
            const auto newRev = revision(updated.value(id).toObject());
            QString line = it.key().leftJustified(23) + oldRev;
            if (!newRev.isEmpty() && oldRev != newRev) line += "  →  " + newRev;
            lines << line;
        }
        report->setPlainText("Dependências do flake  ·  revisão local e alterações\n\n" + lines.join('\n') + "\n");
    }

    void checkForUpdates()
    {
        if (busy != Busy::Idle) {
            return;
        }

        setBusy(Busy::Checking);
        tray->setToolTip(QStringLiteral("Atualizador do sistema — verificando..."));
        setStatus("Verificando atualizações…", "Verificando atualizações…");
        report->setPlainText("Consultando as dependências em uma cópia temporária…");

        checkDir = new QTemporaryDir();
        if (!checkDir->isValid()) {
            finishCheck(false, false);
            return;
        }

        const QString srcFlake = repoDir + QStringLiteral("/flake.nix");
        const QString srcLock = repoDir + QStringLiteral("/flake.lock");
        const QString dstFlake = checkDir->path() + QStringLiteral("/flake.nix");
        const QString dstLock = checkDir->path() + QStringLiteral("/flake.lock");

        if (!QFile::copy(srcFlake, dstFlake) || !QFile::copy(srcLock, dstLock)) {
            appendLog(QStringLiteral("Falha ao copiar flake.nix/flake.lock de %1").arg(repoDir));
            finishCheck(false, false);
            return;
        }

        checkProc = new QProcess(this);
        checkProc->setProcessChannelMode(QProcess::MergedChannels);
        connect(checkProc, &QProcess::finished, this,
                [this](int exitCode, QProcess::ExitStatus exitStatus) {
                    const bool ok = exitStatus == QProcess::NormalExit && exitCode == 0;
                    bool changed = false;
                    if (ok && checkDir) {
                        const QByteArray current = readFileBytes(repoDir + QStringLiteral("/flake.lock"));
                        const QByteArray updated = readFileBytes(checkDir->path() + QStringLiteral("/flake.lock"));
                        const auto before = QJsonDocument::fromJson(current);
                        const auto after = QJsonDocument::fromJson(updated);
                        if (!before.isObject() || !after.isObject()) {
                            finishCheck(false, false);
                            return;
                        }
                        changed = before != after;
                        listInputs(before, after);
                    }
                    finishCheck(ok, changed);
                });
        connect(checkProc, &QProcess::errorOccurred, this,
                [this](QProcess::ProcessError error) {
                    if (error == QProcess::FailedToStart) {
                        appendLog(QStringLiteral("Falha ao iniciar o nix para verificar atualizações"));
                        finishCheck(false, false);
                    }
                });
        QTimer::singleShot(180000, checkProc, [this]() {
            if (checkProc && checkProc->state() != QProcess::NotRunning) {
                report->appendPlainText("A consulta excedeu 3 minutos.");
                checkProc->kill();
            }
        });
        checkProc->start(kNixBin,
                         {QStringLiteral("flake"), QStringLiteral("update"),
                          QStringLiteral("--flake"),
                          QStringLiteral("path:") + checkDir->path()});
    }

    void runLogged(const QString &program,
                   const QStringList &args,
                   const QString &workingDir,
                   const QString &label,
                   std::function<void(bool)> done)
    {
        appendLog(QStringLiteral("\n== %1: %2 %3")
                      .arg(QDateTime::currentDateTime().toString(Qt::ISODate),
                           program,
                           args.join(QLatin1Char(' '))));
        appendLog(label);

        auto *proc = new QProcess(this);
        proc->setWorkingDirectory(workingDir);
        proc->setProcessChannelMode(QProcess::MergedChannels);

        auto flush = [this, proc]() {
            const QByteArray data = proc->readAllStandardOutput();
            if (data.isEmpty()) {
                return;
            }
            QFile file(logPath);
            if (file.open(QIODevice::WriteOnly | QIODevice::Append)) {
                file.write(data);
            }
        };

        connect(proc, &QProcess::readyReadStandardOutput, this, flush);
        connect(proc, &QProcess::finished, this,
                [this, proc, flush, done](int exitCode, QProcess::ExitStatus exitStatus) {
                    flush();
                    const bool ok = exitStatus == QProcess::NormalExit && exitCode == 0;
                    appendLog(QStringLiteral("-- término: exit=%1 status=%2")
                                  .arg(exitCode)
                                  .arg(exitStatus == QProcess::NormalExit ? QStringLiteral("normal")
                                                                          : QStringLiteral("crash")));
                    proc->deleteLater();
                    done(ok);
                });
        connect(proc, &QProcess::errorOccurred, this,
                [this, proc, done](QProcess::ProcessError error) {
                    if (error == QProcess::FailedToStart) {
                        appendLog(QStringLiteral("Falha ao iniciar: ") + proc->program());
                        proc->deleteLater();
                        done(false);
                    }
                });
        proc->start(program, args);
    }

    void startUpdate(bool updateInputs)
    {
        if (busy != Busy::Idle) {
            return;
        }

        QMessageBox confirm(QMessageBox::Question, "Confirmar alteração",
            updateInputs ? "Atualizar o flake.lock e aplicar o sistema, incluindo as alterações locais?"
                         : "Aplicar a configuração local sem atualizar os inputs do flake?",
            QMessageBox::Yes | QMessageBox::Cancel, &dialog);
        confirm.setInformativeText(repoDir + "#yuhw-pc\nO sistema pedirá sua autorização para o switch.");
        confirm.setDefaultButton(QMessageBox::Cancel);
        if (confirm.exec() != QMessageBox::Yes || busy != Busy::Idle) return;
        if (updateInputs) {
            const QString backup = stateDir + "/flake.lock." + QDateTime::currentDateTime().toString("yyyyMMdd-HHmmss");
            if (!QFile::copy(repoDir + "/flake.lock", backup)) {
                QMessageBox::warning(&dialog, "Atualização cancelada", "Não foi possível salvar o backup do flake.lock.");
                return;
            }
        }
        QFile::remove(logPath);
        appendLog(QStringLiteral("Atualização iniciada em %1")
                      .arg(QDateTime::currentDateTime().toString(Qt::ISODate)));
        setBusy(Busy::Updating);
        tray->setIcon(iconUpdate);
        updateStage = updateInputs ? "Atualizando flake.lock…" : "Preparando rebuild…";
        updateStart = QDateTime::currentDateTime();
        progressTick->start();
        tickUpdateStatus();
        tabs->setCurrentIndex(1);
        refreshLogView();
        if (!updateInputs) {
            runRebuild();
            return;
        }
        runLogged(kNixBin,
                  {QStringLiteral("flake"), QStringLiteral("update"),
                   QStringLiteral("--flake"), repoDir},
                  repoDir,
                  QStringLiteral("Atualizando flake.lock..."),
                  [this](bool ok) {
                      if (!ok) {
                          finishUpdate(false);
                          return;
                      }
                      runRebuild();
                  });
    }

    void runRebuild()
    {
        updateStage = "Autorização, compilação e ativação…";
        tickUpdateStatus();
        runLogged(kPkexecBin,
                  {"/run/current-system/sw/bin/env", "PATH=/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin",
                   "GIT_CONFIG_COUNT=1", "GIT_CONFIG_KEY_0=safe.directory",
                   "GIT_CONFIG_VALUE_0=" + QFileInfo(repoDir).canonicalFilePath(),
                   kNixosRebuild, "switch", "--flake", repoDir + "#yuhw-pc"},
                  QDir::homePath(), "Aguardando autorização para aplicar o sistema…",
                  [this](bool ok) { finishUpdate(ok); });
    }

    void finishUpdate(bool ok)
    {
        progressTick->stop();
        updateStage.clear();
        setBusy(Busy::Idle);

        if (ok) {
            notifiedUpdate = false;
            tray->setIcon(iconIdle);
            setStatus(QStringLiteral("Sistema atualizado"),
                      QStringLiteral("Configuração aplicada com sucesso"));
            notify(QStringLiteral("Sistema atualizado"),
                   QStringLiteral("Configuração aplicada com sucesso."),
                   QStringLiteral("nix-updater-tray.svg"),
                   8000);
        } else {
            tray->setIcon(iconUpdate);
            setStatus(QStringLiteral("Falha na atualização"),
                      QStringLiteral("Falha na atualização — veja o log"));
            notify(QStringLiteral("Falha na atualização"),
                   QStringLiteral("A operação falhou ou foi cancelada. Abra o atualizador para ver o log."),
                   QStringLiteral("nix-updater-tray-update.svg"),
                   8000);
        }
        refreshLogView();
        if (ok) QTimer::singleShot(3000, this, &UpdaterTray::checkForUpdates);
    }

    void buildWindow()
    {
        dialog.setWindowTitle("Atualizador do sistema");
        dialog.setWindowIcon(iconIdle);
        dialog.resize(810, 540);
        dialog.setStyleSheet(R"(
            QLabel#headline { font-size: 22px; font-weight: 600; }
            QPushButton { border-radius: 16px; padding: 9px 16px; background: palette(alternate-base); border: 1px solid palette(mid); }
            QPushButton:hover, QPushButton#primary:enabled { background: palette(highlight); color: palette(highlighted-text); }
            QPlainTextEdit { background: palette(base); border: 1px solid palette(mid); padding: 12px; border-radius: 12px; }
            QTabWidget::pane { border: 0; }
            QProgressBar { max-height: 5px; border: none; }
        )");
        auto *layout = new QVBoxLayout(&dialog);
        layout->setContentsMargins(24, 22, 24, 22);
        layout->setSpacing(12);
        headline = new QLabel("Atualizador do sistema");
        headline->setObjectName("headline");
        layout->addWidget(headline);
        layout->addWidget(new QLabel("NixOS  ·  yuhw-pc  ·  " + repoDir));
        checked = new QLabel("Aguardando a primeira verificação…");
        layout->addWidget(checked);
        progress = new QProgressBar;
        progress->setRange(0, 0);
        progress->hide();
        layout->addWidget(progress);
        tabs = new QTabWidget;
        report = new QPlainTextEdit;
        logView = new QPlainTextEdit;
        for (auto *view : {report, logView}) {
            view->setReadOnly(true);
            view->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        }
        tabs->addTab(report, "Verificação");
        tabs->addTab(logView, "Progresso e log");
        layout->addWidget(tabs, 1);
        auto *row = new QHBoxLayout;
        auto *copy = new QPushButton("Copiar texto");
        connect(copy, &QPushButton::clicked, this, [this]() {
            QApplication::clipboard()->setText((tabs->currentIndex() ? logView : report)->toPlainText());
        });
        row->addWidget(copy);
        row->addStretch();
        check = new QPushButton("Verificar");
        rebuild = new QPushButton("Rebuild");
        rebuild->setToolTip("Aplicar a configuração atual sem atualizar o flake.lock");
        apply = new QPushButton("Atualizar e aplicar");
        apply->setObjectName("primary");
        for (auto *b : {check, rebuild, apply}) row->addWidget(b);
        connect(check, &QPushButton::clicked, this, [this]() {
            tabs->setCurrentIndex(0);
            checkForUpdates();
        });
        connect(rebuild, &QPushButton::clicked, this, [this]() { startUpdate(false); });
        connect(apply, &QPushButton::clicked, this, [this]() { startUpdate(true); });
        layout->addLayout(row);
        layout->addWidget(new QLabel("Fechar a janela mantém o atualizador na bandeja."));
        auto *refresh = new QTimer(this);
        connect(refresh, &QTimer::timeout, this, [this]() {
            if (busy == Busy::Updating) refreshLogView();
        });
        refresh->start(600);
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
        setColor(QStringLiteral("Colors:Button"), QStringLiteral("BackgroundNormal"), QPalette::Button);
        setColor(QStringLiteral("Colors:Button"), QStringLiteral("ForegroundNormal"), QPalette::ButtonText);
        setColor(QStringLiteral("Colors:Selection"), QStringLiteral("BackgroundNormal"), QPalette::Highlight);
        setColor(QStringLiteral("Colors:Selection"), QStringLiteral("BackgroundNormal"), QPalette::Accent);
        setColor(QStringLiteral("Colors:Selection"), QStringLiteral("ForegroundNormal"), QPalette::HighlightedText);
        QApplication::setPalette(palette);
        // O QSS deste app referencia palette(...); reaplicar força o Qt a
        // reavaliar os seletores e os botões com o palette novo.
        const QString css = dialog.styleSheet();
        dialog.setStyleSheet(QString());
        dialog.setStyleSheet(css);
    }

    QString repoDir;
    QString stateDir;
    QString logPath;
    QFileSystemWatcher *paletteWatcher = nullptr;
    QTimer *paletteReload = nullptr;

    QIcon iconIdle;
    QIcon iconUpdate;

    QSystemTrayIcon *tray = nullptr;
    QMenu *menu = nullptr;
    QAction *statusAction = nullptr;
    QAction *checkAction = nullptr;
    QAction *quitAction = nullptr;
    QTimer *timer = nullptr;
    QTimer *progressTick = nullptr;
    QDialog dialog;
    QLabel *headline, *checked;
    QPushButton *check, *rebuild, *apply;
    QProgressBar *progress;
    QTabWidget *tabs;
    QPlainTextEdit *report, *logView;

    QString updateStage;
    QDateTime updateStart;

    QProcess *checkProc = nullptr;
    QTemporaryDir *checkDir = nullptr;
    Busy busy = Busy::Idle;
    bool notifiedUpdate = false;
};

} // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("nix-updater-tray"));
    app.setApplicationDisplayName(QStringLiteral("Atualizador do sistema"));
    app.setDesktopFileName(QStringLiteral("nix-updater-tray"));
    app.setQuitOnLastWindowClosed(false);

    const bool background = app.arguments().contains("--tray");
    const QString name = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + "/nix-updater-tray";
    QLocalServer server;
    server.setSocketOptions(QLocalServer::AbstractNamespaceOption);
    if (!server.listen(name)) {
        QLocalSocket client;
        client.setSocketOptions(QLocalSocket::AbstractNamespaceOption);
        client.connectToServer(name);
        if (!client.waitForConnected(1500)) return 1;
        if (!background) {
            client.write("open\n");
            client.waitForBytesWritten(1500);
        }
        return 0;
    }
    UpdaterTray updater;
    QObject::connect(&server, &QLocalServer::newConnection, &updater, [&]() {
        while (auto *socket = server.nextPendingConnection()) {
            QObject::connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
            QObject::connect(socket, &QLocalSocket::readyRead, &updater, [socket, &updater]() {
                if (socket->canReadLine() && socket->readLine() == "open\n") updater.openWindow();
            });
        }
    });
    if (!background) updater.openWindow();
    return app.exec();
}
