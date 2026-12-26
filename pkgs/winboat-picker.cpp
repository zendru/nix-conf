#include <QApplication>
#include <QDialog>
#include <QFile>
#include <QHBoxLayout>
#include <QIcon>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPixmap>
#include <QPushButton>
#include <QStyle>
#include <QVBoxLayout>

#include <cstdio>

namespace
{
QPixmap decodePixmap(const QString &b64)
{
    if (b64.isEmpty()) {
        return {};
    }
    const QByteArray data = QByteArray::fromBase64(b64.toLatin1());
    QPixmap pixmap;
    if (!pixmap.loadFromData(data)) {
        return {};
    }
    return pixmap;
}

QIcon iconFor(const QJsonObject &item)
{
    const QPixmap pixmap = decodePixmap(item.value(QStringLiteral("icon")).toString());
    if (!pixmap.isNull()) {
        return QIcon(pixmap);
    }
    const QString themed = item.value(QStringLiteral("iconName")).toString();
    if (!themed.isEmpty()) {
        const QIcon icon = QIcon::fromTheme(themed);
        if (!icon.isNull()) {
            return icon;
        }
    }
    for (const char *fallback : {"winboat", "application-x-executable"}) {
        const QIcon icon = QIcon::fromTheme(QString::fromLatin1(fallback));
        if (!icon.isNull()) {
            return icon;
        }
    }
    return QApplication::style()->standardIcon(QStyle::SP_FileIcon);
}

// A barra de pesquisa continua com o foco enquanto as setas mudam a seleção
// na grade, e Enter abre o app selecionado.
class SearchEdit : public QLineEdit
{
public:
    using QLineEdit::QLineEdit;
    QListWidget *list = nullptr;

protected:
    void keyPressEvent(QKeyEvent *event) override
    {
        const int key = event->key();
        if (list && list->count() > 0 && (key == Qt::Key_Down || key == Qt::Key_Up)) {
            const int count = list->count();
            const int step = key == Qt::Key_Down ? 1 : -1;
            int row = list->currentRow();
            if (row < 0) {
                row = key == Qt::Key_Down ? -1 : count;
            }
            for (int i = 0; i < count; ++i) {
                row = (row + step + count) % count;
                if (!list->item(row)->isHidden()) {
                    list->setCurrentRow(row);
                    break;
                }
            }
            return;
        }
        QLineEdit::keyPressEvent(event);
    }
};
}

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("winboat-picker"));
    QApplication::setDesktopFileName(QStringLiteral("winboat-rdp"));

    QString title = QStringLiteral("Apps do Windows (WinBoat)");
    int selectIndex = -1;
    for (int i = 1; i < argc; ++i) {
        const QByteArray arg(argv[i]);
        if (arg == "--title" && i + 1 < argc) {
            title = QString::fromLocal8Bit(argv[++i]);
        } else if (arg == "--select" && i + 1 < argc) {
            selectIndex = QByteArray(argv[++i]).toInt();
        }
    }

    QFile input;
    if (!input.open(stdin, QIODevice::ReadOnly)) {
        return 2;
    }
    const QByteArray raw = input.readAll();
    QJsonParseError error{};
    const QJsonDocument document = QJsonDocument::fromJson(raw, &error);
    if (error.error != QJsonParseError::NoError || !document.isArray()) {
        return 2;
    }
    const QJsonArray items = document.array();

    QDialog dialog;
    dialog.setWindowTitle(title);
    dialog.resize(700, 580);
    dialog.setMinimumSize(520, 380);
    dialog.setStyleSheet(QStringLiteral(R"(
        QDialog { background: #1b1d23; }
        QWidget { color: #eef1f8; font-size: 13px; }
        QLineEdit {
            background: #272b34; color: #eef1f8; border: 1px solid #3a4150;
            border-radius: 9px; padding: 9px 12px; font-size: 14px;
            selection-background-color: #3f6fd8;
        }
        QLineEdit:focus { border: 1px solid #7aa2ff; }
        QListWidget {
            background: #20232b; border: 1px solid #2e333f; border-radius: 10px;
            outline: 0; padding: 6px;
        }
        QListWidget::item { border-radius: 8px; padding: 8px 4px; color: #dfe5f0; }
        QListWidget::item:hover { background: #2a3140; }
        QListWidget::item:selected { background: #314a7d; color: #ffffff; }
        QPushButton {
            background: #2b303b; border: 1px solid #3a4150; border-radius: 8px;
            padding: 7px 16px; color: #eef1f8;
        }
        QPushButton:hover { background: #363d4c; }
        QPushButton:default { background: #315fa8; border-color: #4c7fe0; }
        QPushButton:default:hover { background: #3a6ec0; }
        QLabel#status { color: #9aa6bd; }
    )"));

    auto *layout = new QVBoxLayout(&dialog);
    layout->setContentsMargins(14, 14, 14, 12);
    layout->setSpacing(10);

    auto *search = new SearchEdit(&dialog);
    search->setPlaceholderText(QStringLiteral("Pesquisar apps do Windows..."));
    search->setClearButtonEnabled(true);
    const QIcon searchIcon = QIcon::fromTheme(QStringLiteral("search"));
    if (!searchIcon.isNull()) {
        search->addAction(searchIcon, QLineEdit::LeadingPosition);
    }
    layout->addWidget(search);

    auto *list = new QListWidget(&dialog);
    list->setViewMode(QListView::IconMode);
    list->setIconSize(QSize(40, 40));
    list->setGridSize(QSize(112, 96));
    list->setResizeMode(QListView::Adjust);
    list->setMovement(QListView::Static);
    list->setWrapping(true);
    list->setWordWrap(true);
    list->setTextElideMode(Qt::ElideNone);
    list->setSelectionMode(QAbstractItemView::SingleSelection);
    list->setSpacing(4);
    search->list = list;
    layout->addWidget(list, 1);

    auto *footer = new QHBoxLayout();
    auto *status = new QLabel(&dialog);
    status->setObjectName(QStringLiteral("status"));
    footer->addWidget(status, 1);
    auto *cancel = new QPushButton(QStringLiteral("Cancelar"), &dialog);
    auto *create = new QPushButton(QStringLiteral("Criar atalho"), &dialog);
    auto *remove = new QPushButton(QStringLiteral("Remover atalho"), &dialog);
    auto *open = new QPushButton(QStringLiteral("Abrir"), &dialog);
    open->setDefault(true);
    create->setToolTip(QStringLiteral("Criar atalho na área de trabalho e no menu do KDE para o app selecionado"));
    remove->setToolTip(QStringLiteral("Remover o atalho criado deste app"));
    footer->addWidget(cancel);
    footer->addWidget(create);
    footer->addWidget(remove);
    footer->addWidget(open);
    layout->addLayout(footer);

    for (qsizetype i = 0; i < items.size(); ++i) {
        const QJsonObject item = items.at(i).toObject();
        const QString name = item.value(QStringLiteral("name")).toString();
        const QString path = item.value(QStringLiteral("path")).toString();
        auto *row = new QListWidgetItem(iconFor(item), name, list);
        row->setData(Qt::UserRole, int(i));
        row->setTextAlignment(Qt::AlignHCenter | Qt::AlignTop);
        row->setToolTip(path.isEmpty() ? name : path);
        row->setSizeHint(QSize(106, 88));
    }

    auto visibleCount = [list]() {
        int visible = 0;
        for (int i = 0; i < list->count(); ++i) {
            if (!list->item(i)->isHidden()) {
                ++visible;
            }
        }
        return visible;
    };
    auto selectFirstVisible = [list]() {
        for (int i = 0; i < list->count(); ++i) {
            if (!list->item(i)->isHidden()) {
                list->setCurrentRow(i);
                return;
            }
        }
        list->clearSelection();
        list->setCurrentItem(nullptr);
    };
    auto selectByAppIndex = [list](int appIndex) {
        if (appIndex < 0) {
            return false;
        }
        for (int i = 0; i < list->count(); ++i) {
            auto *row = list->item(i);
            if (!row->isHidden() && row->data(Qt::UserRole).toInt() == appIndex) {
                list->setCurrentRow(i);
                return true;
            }
        }
        return false;
    };
    auto updateState = [list, status, create, remove, open, &items, &visibleCount]() {
        auto *row = list->currentItem();
        const bool visible = row && !row->isHidden();
        const int index = visible ? row->data(Qt::UserRole).toInt() : -1;
        const QJsonObject object = index >= 0 ? items.at(index).toObject() : QJsonObject();
        const bool program = object.value(QStringLiteral("kind")).toString() == QLatin1String("program");
        const bool hasShortcut = program && !object.value(QStringLiteral("shortcutId")).toString().isEmpty();
        create->setEnabled(visible && program && !hasShortcut);
        remove->setEnabled(visible && hasShortcut);
        open->setEnabled(visible);
        QString text = QStringLiteral("%1 de %2 apps").arg(visibleCount()).arg(list->count());
        if (hasShortcut) {
            text += QStringLiteral("  •  atalho criado");
        } else if (program && visible) {
            text += QStringLiteral("  •  sem atalho");
        }
        status->setText(text);
    };
    auto filter = [list, &selectFirstVisible, &updateState](const QString &text) {
        const QString needle = text.trimmed();
        for (int i = 0; i < list->count(); ++i) {
            auto *row = list->item(i);
            row->setHidden(!needle.isEmpty() && !row->text().contains(needle, Qt::CaseInsensitive));
        }
        selectFirstVisible();
        updateState();
    };
    QObject::connect(search, &QLineEdit::textChanged, &dialog, filter);
    QObject::connect(list, &QListWidget::currentItemChanged, &dialog,
                     [&updateState](QListWidgetItem *, QListWidgetItem *) { updateState(); });
    filter(QString());
    if (selectIndex >= 0) {
        selectByAppIndex(selectIndex);
        updateState();
    }

    int selectedIndex = -1;
    QString selectedAction;
    auto acceptWith = [&](const QString &action) {
        auto *row = list->currentItem();
        if (!row || row->isHidden()) {
            return;
        }
        const int index = row->data(Qt::UserRole).toInt();
        const QJsonObject object = items.at(index).toObject();
        const bool program = object.value(QStringLiteral("kind")).toString() == QLatin1String("program");
        const bool hasShortcut = program && !object.value(QStringLiteral("shortcutId")).toString().isEmpty();
        if (action == QLatin1String("shortcut") && !(program && !hasShortcut)) {
            return;
        }
        if (action == QLatin1String("remove") && !(program && hasShortcut)) {
            return;
        }
        selectedIndex = index;
        selectedAction = action;
        dialog.accept();
    };
    QObject::connect(search, &QLineEdit::returnPressed, &dialog,
                     [&acceptWith]() { acceptWith(QStringLiteral("open")); });
    QObject::connect(list, &QListWidget::itemActivated, &dialog,
                     [&acceptWith](QListWidgetItem *) { acceptWith(QStringLiteral("open")); });
    QObject::connect(create, &QPushButton::clicked, &dialog,
                     [&acceptWith]() { acceptWith(QStringLiteral("shortcut")); });
    QObject::connect(remove, &QPushButton::clicked, &dialog,
                     [&acceptWith]() { acceptWith(QStringLiteral("remove")); });
    QObject::connect(open, &QPushButton::clicked, &dialog,
                     [&acceptWith]() { acceptWith(QStringLiteral("open")); });
    QObject::connect(cancel, &QPushButton::clicked, &dialog, &QDialog::reject);

    search->setFocus();
    updateState();
    if (dialog.exec() != QDialog::Accepted || selectedIndex < 0) {
        return 1;
    }
    std::printf("%s %d\n", selectedAction.toUtf8().constData(), selectedIndex);
    return 0;
}
