#include <KAbstractFileItemActionPlugin>
#include <KFileItemListProperties>
#include <KPluginFactory>

#include <QAction>
#include <QDir>
#include <QIcon>
#include <QMenu>
#include <QProcess>
#include <QUrl>

class GoogleDriveShareAction : public KAbstractFileItemActionPlugin
{
    Q_OBJECT

public:
    GoogleDriveShareAction(QObject *parent, const QVariantList &)
        : KAbstractFileItemActionPlugin(parent)
    {
    }

    QList<QAction *> actions(const KFileItemListProperties &properties, QWidget *parentWidget) override
    {
        const QList<QUrl> urls = properties.urlList();
        if (urls.isEmpty()) {
            return {};
        }

        const QString mount = QDir::cleanPath(QDir::homePath() + QStringLiteral("/GoogleDrive")) + QLatin1Char('/');
        QStringList paths;
        for (const QUrl &url : urls) {
            if (!url.isLocalFile()) {
                return {};
            }
            const QString path = QDir::cleanPath(url.toLocalFile());
            if (!path.startsWith(mount) || path.size() <= mount.size()) {
                return {};
            }
            paths << path;
        }

        auto *share = new QAction(QIcon::fromTheme(QStringLiteral("insert-link")),
                                  QStringLiteral("Copiar link público (expira em 1 dia)"), parentWidget);
        connect(share, &QAction::triggered, share, [paths]() {
            QStringList args{QStringLiteral("share")};
            args << paths;
            QProcess::startDetached(QStringLiteral("/run/current-system/sw/bin/google-drive-share"), args);
        });

        if (parentWidget) {
            auto *menu = new QMenu(parentWidget);
            menu->addAction(share);
            auto *root = new QAction(QIcon::fromTheme(QStringLiteral("folder-cloud")),
                                     QStringLiteral("Google Drive"), parentWidget);
            root->setMenu(menu);
            return {root};
        }

        share->setText(QStringLiteral("Google Drive — Copiar link público (expira em 1 dia)"));
        return {share};
    }
};

K_PLUGIN_CLASS_WITH_JSON(GoogleDriveShareAction, "google-drive-action.json")

#include "google-drive-action.moc"
