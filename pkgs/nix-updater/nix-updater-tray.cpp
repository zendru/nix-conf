#include <QAction>
#include <QApplication>
#include <QDateTime>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QFile>
#include <QFileInfo>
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
        updateAction = menu->addAction(QStringLiteral("Atualizar sistema agora"));
        checkAction = menu->addAction(QStringLiteral("Verificar atualizações"));
        logAction = menu->addAction(QStringLiteral("Ver último log"));
        menu->addSeparator();
        quitAction = menu->addAction(QStringLiteral("Sair"));

        connect(updateAction, &QAction::triggered, this, &UpdaterTray::startUpdate);
        connect(checkAction, &QAction::triggered, this, &UpdaterTray::checkForUpdates);
        connect(logAction, &QAction::triggered, this, &UpdaterTray::showLog);
        connect(quitAction, &QAction::triggered, qApp, &QApplication::quit);

        tray->setContextMenu(menu);
        tray->show();

        timer = new QTimer(this);
        timer->setInterval(6 * 60 * 60 * 1000);
        connect(timer, &QTimer::timeout, this, &UpdaterTray::checkForUpdates);
        timer->start();

        progressTick = new QTimer(this);
        progressTick->setInterval(1000);
        connect(progressTick, &QTimer::timeout, this, &UpdaterTray::tickUpdateStatus);

        QTimer::singleShot(2500, this, &UpdaterTray::checkForUpdates);
    }

    ~UpdaterTray() override
    {
        delete menu;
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
        updateAction->setEnabled(idle);
        checkAction->setEnabled(idle);
        logAction->setEnabled(true);
    }

    void setStatus(const QString &text, const QString &toolTip)
    {
        statusAction->setText(text);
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
        tray->setToolTip(QStringLiteral("Atualizador do sistema — %1").arg(text));
        if (logStatusLabel) {
            logStatusLabel->setText(QStringLiteral("Atualizando: %1 (%2)").arg(updateStage, elapsed));
        }
    }

    void refreshLogView()
    {
        if (!logView) {
            return;
        }
        QFile file(logPath);
        QString text;
        if (file.open(QIODevice::ReadOnly | QIODevice::Text)) {
            QByteArray data = file.readAll();
            const int maxBytes = 500 * 1024;
            if (data.size() > maxBytes) {
                data = data.right(maxBytes);
            }
            text = QString::fromUtf8(data);
        } else {
            text = QStringLiteral("Nenhum log ainda.");
        }
        if (logView->toPlainText() != text) {
            logView->setPlainText(text);
            logView->verticalScrollBar()->setValue(logView->verticalScrollBar()->maximum());
        }
    }

    void finishCheck(bool ok, bool changed)
    {
        if (checkProc) {
            checkProc->deleteLater();
            checkProc = nullptr;
        }
        if (checkDir) {
            delete checkDir;
            checkDir = nullptr;
        }

        setBusy(Busy::Idle);

        if (!ok) {
            updateAvailable = false;
            tray->setIcon(iconIdle);
            setStatus(QStringLiteral("Falha ao verificar atualizações"),
                      QStringLiteral("Atualizador do sistema — falha ao verificar"));
            return;
        }

        updateAvailable = changed;
        if (changed) {
            tray->setIcon(iconUpdate);
            setStatus(QStringLiteral("Atualizações disponíveis"),
                      QStringLiteral("Atualizações do sistema disponíveis — botão direito para atualizar"));
            if (!notifiedUpdate && tray->isVisible()) {
                notify(QStringLiteral("Atualizações disponíveis"),
                       QStringLiteral("Há atualizações no flake. Botão direito no ícone da bandeja para atualizar."),
                       QStringLiteral("nix-updater-tray-update.svg"),
                       6000);
                notifiedUpdate = true;
            }
        } else {
            tray->setIcon(iconIdle);
            setStatus(QStringLiteral("Sistema atualizado"),
                      QStringLiteral("Atualizador do sistema — tudo atualizado"));
            notifiedUpdate = false;
        }
    }

    void checkForUpdates()
    {
        if (busy != Busy::Idle) {
            return;
        }

        setBusy(Busy::Checking);
        tray->setToolTip(QStringLiteral("Atualizador do sistema — verificando..."));
        statusAction->setText(QStringLiteral("Verificando atualizações..."));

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
                        changed = !current.isEmpty() && current != updated;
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

    void startUpdate()
    {
        if (busy != Busy::Idle) {
            return;
        }

        QFile::remove(logPath);
        appendLog(QStringLiteral("Atualização iniciada em %1")
                      .arg(QDateTime::currentDateTime().toString(Qt::ISODate)));
        setBusy(Busy::Updating);
        tray->setIcon(iconUpdate);
        updateAction->setText(QStringLiteral("Atualizando..."));
        logAction->setText(QStringLiteral("Ver progresso / log"));
        updateStage = QStringLiteral("Atualizando flake.lock...");
        updateStart = QDateTime::currentDateTime();
        logStatusText = QStringLiteral("Atualização em andamento...");
        progressTick->start();
        tickUpdateStatus();
        notify(QStringLiteral("Atualização iniciada"),
               QStringLiteral("Acompanhe o progresso na janela de log ou no menu da bandeja."),
               QStringLiteral("nix-updater-tray-update.svg"),
               5000);
        showLog();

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
                      updateStage = QStringLiteral("Compilando/ativando sistema...");
                      tickUpdateStatus();
                      appendLog(QStringLiteral("Executando rebuild via pkexec (senha do polkit)..."));
                      // pkexec limpa o PATH; sem /run/current-system/sw/bin o
                      // nixos-rebuild (via root) não encontra o git.
                      const QString pkexecPath =
                          QStringLiteral("/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin");
                      runLogged(kPkexecBin,
                                {QStringLiteral("/run/current-system/sw/bin/env"),
                                 QStringLiteral("PATH=") + pkexecPath,
                                 QStringLiteral("GIT_CONFIG_COUNT=1"),
                                 QStringLiteral("GIT_CONFIG_KEY_0=safe.directory"),
                                 QStringLiteral("GIT_CONFIG_VALUE_0=*"),
                                 kNixosRebuild, QStringLiteral("switch"),
                                 QStringLiteral("--flake"), repoDir + QStringLiteral("#yuhw-pc")},
                                QDir::homePath(),
                                QStringLiteral("nixos-rebuild switch..."),
                                [this](bool rebuildOk) { finishUpdate(rebuildOk); });
                  });
    }

    void finishUpdate(bool ok)
    {
        if (updateAction) {
            updateAction->setText(QStringLiteral("Atualizar sistema agora"));
        }
        if (logAction) {
            logAction->setText(QStringLiteral("Ver último log"));
        }
        progressTick->stop();
        updateStage.clear();
        setBusy(Busy::Idle);

        if (ok) {
            updateAvailable = false;
            notifiedUpdate = false;
            tray->setIcon(iconIdle);
            logStatusText = QStringLiteral("Atualização concluída com sucesso.");
            setStatus(QStringLiteral("Sistema atualizado"),
                      QStringLiteral("Sistema atualizado — reinicie/logout se o KWin/Plasma mudou"));
            notify(QStringLiteral("Sistema atualizado"),
                   QStringLiteral("Rebuild concluído com sucesso. Reinicie ou faça logout se o KWin/Plasma mudou."),
                   QStringLiteral("nix-updater-tray.svg"),
                   8000);
        } else {
            tray->setIcon(iconUpdate);
            logStatusText = QStringLiteral("Falha na atualização — veja o log abaixo.");
            setStatus(QStringLiteral("Falha na atualização"),
                      QStringLiteral("Falha na atualização — veja o log"));
            notify(QStringLiteral("Falha na atualização"),
                   QStringLiteral("O update/rebuild falhou. Botão direito no ícone > 'Ver último log'."),
                   QStringLiteral("nix-updater-tray-update.svg"),
                   8000);
        }
        if (logStatusLabel) {
            logStatusLabel->setText(logStatusText);
        }
        refreshLogView();
    }

    void showLog()
    {
        if (logDialog) {
            logDialog->show();
            logDialog->raise();
            logDialog->activateWindow();
            refreshLogView();
            if (busy == Busy::Updating) {
                tickUpdateStatus();
            } else {
                logStatusLabel->setText(logStatusText);
            }
            return;
        }

        logDialog = new QDialog();
        logDialog->setAttribute(Qt::WA_DeleteOnClose, false);
        logDialog->setWindowTitle(QStringLiteral("Atualizador do sistema — progresso / log"));
        logDialog->resize(860, 560);
        logDialog->setStyleSheet(QStringLiteral(R"(
            QDialog { background-color: #141c21; color: #e6edf3; }
            QLabel { color: #cfdae2; }
            QPlainTextEdit {
                background-color: #0b1217;
                color: #e6edf3;
                border: 1px solid #2b3c47;
                border-radius: 6px;
                padding: 8px;
                selection-background-color: #2c536d;
            }
            QPushButton {
                background-color: #22343f;
                color: #e6edf3;
                border: 1px solid #3a4d59;
                border-radius: 8px;
                padding: 6px 14px;
            }
        )"));

        auto *layout = new QVBoxLayout(logDialog);
        logStatusLabel = new QLabel(logStatusText.isEmpty()
                                        ? QStringLiteral("Nenhuma atualização em andamento.")
                                        : logStatusText,
                                    logDialog);
        layout->addWidget(logStatusLabel);

        logView = new QPlainTextEdit(logDialog);
        logView->setReadOnly(true);
        logView->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        layout->addWidget(logView, 1);

        auto *buttons = new QDialogButtonBox(QDialogButtonBox::Close, logDialog);
        connect(buttons, &QDialogButtonBox::rejected, logDialog, &QDialog::reject);
        layout->addWidget(buttons);

        logRefreshTimer = new QTimer(logDialog);
        logRefreshTimer->setInterval(500);
        connect(logRefreshTimer, &QTimer::timeout, this, &UpdaterTray::refreshLogView);
        logRefreshTimer->start();

        connect(logDialog, &QDialog::finished, this, [this]() {
            if (logDialog) {
                logDialog->deleteLater();
            }
            logDialog = nullptr;
            logView = nullptr;
            logStatusLabel = nullptr;
            logRefreshTimer = nullptr;
        });

        logDialog->show();
        logDialog->raise();
        logDialog->activateWindow();
        refreshLogView();
    }

    QString repoDir;
    QString stateDir;
    QString logPath;

    QIcon iconIdle;
    QIcon iconUpdate;

    QSystemTrayIcon *tray = nullptr;
    QMenu *menu = nullptr;
    QAction *statusAction = nullptr;
    QAction *updateAction = nullptr;
    QAction *checkAction = nullptr;
    QAction *logAction = nullptr;
    QAction *quitAction = nullptr;
    QTimer *timer = nullptr;
    QTimer *progressTick = nullptr;

    QDialog *logDialog = nullptr;
    QPlainTextEdit *logView = nullptr;
    QLabel *logStatusLabel = nullptr;
    QTimer *logRefreshTimer = nullptr;
    QString logStatusText = QStringLiteral("Nenhuma atualização em andamento.");

    QString updateStage;
    QDateTime updateStart;

    QProcess *checkProc = nullptr;
    QTemporaryDir *checkDir = nullptr;
    Busy busy = Busy::Idle;
    bool updateAvailable = false;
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

    if (!QSystemTrayIcon::isSystemTrayAvailable()) {
        return 1;
    }

    UpdaterTray updater;
    return app.exec();
}
