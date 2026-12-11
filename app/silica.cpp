//go:build silica

// Keel (Silica on Qt 6, Sailfish OS): its SailfishApp makes the application and the
// window, in direct mode (no qt-runner): Lipstick shows the window and its cover.
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickView>
#include <QUrl>
#include <sailfishapp.h>

#include "silica.h"

static QQuickView *view;

void silica_application(int *argc, char **argv)
{
    SailfishApp::application(*argc, argv);
}

void *silica_view(void)
{
    view = SailfishApp::createView();
    return view->rootContext();
}

void *silica_show(const char *qml)
{
    view->setSource(QUrl::fromLocalFile(QString::fromUtf8(qml)));
    view->show();
    return view->rootObject();
}
