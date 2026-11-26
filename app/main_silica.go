//go:build silica

// Sailfish OS with Keel (Silica on Qt 6): a native Silica UI (qml-sailfish/), started by
// Keel's SailfishApp in direct mode. The desktop's main is main_desktop.go.
// Keel's headers and library are in .keel/, fetched by packaging/sailfish/build.sh (SILICA=1).
package main

/*
#cgo pkg-config: Qt6Quick
#cgo CXXFLAGS: -std=c++17
#cgo CXXFLAGS: -I${SRCDIR}/../.keel/usr/include/keel/sailfishapp
#cgo LDFLAGS: -L${SRCDIR}/../.keel/usr/lib64 -Wl,-rpath-link,${SRCDIR}/../.keel/usr/lib64 -lkeel-sailfishapp
#include <stdlib.h>
#include "silica.h"
*/
import "C"

import (
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"syscall"
	"unsafe"

	qt "github.com/mappu/miqt/qt6"
	"github.com/mappu/miqt/qt6/mainthread"
	"github.com/mappu/miqt/qt6/qml"
)

// Qt's application and its loop must stay on the process's main thread: Keel's is made in
// C (silica.cpp), where miqt does not pin the thread as for its own.
func init() { runtime.LockOSThread() }

func main() {
	sailfishEnv()
	if running(false) { // a copy runs: it was asked to show itself (MPRIS Raise)
		return
	}
	logFile()
	qtSetup()
	silicaApplication()
	log.Println("start (silica), pid", os.Getpid())
	exe, _ := os.Executable()
	dir := qmlDir("ryugin.qml", os.Getenv("RYUGIN_QML"),
		filepath.Join(filepath.Dir(exe), "qml-sailfish"), "/usr/share/"+appID+"/qml-sailfish")
	ctx := qml.UnsafeNewQQmlContext(C.silica_view())
	bridge := setContext(ctx)
	// tests/silica.sh: the page to open first, and where to save the window's picture.
	for name, env := range map[string]string{"goStartPage": "RYUGIN_PAGE", "goShot": "RYUGIN_SHOT", "goScroll": "RYUGIN_SCROLL"} {
		if v := os.Getenv(env); v != "" {
			ctx.SetContextProperty2(name, qt.NewQVariant14(v))
		}
	}
	path := C.CString(filepath.Join(dir, "ryugin.qml"))
	root := qt.UnsafeNewQObject(C.silica_show(path))
	C.free(unsafe.Pointer(path))
	if root == nil {
		log.Fatal("QML failed to load (set RYUGIN_QML to the qml-sailfish folder)")
	}
	send := sender(root)
	bridge.OnObjectNameChanged(fromQML(startMpris(send), send))

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGTERM, os.Interrupt)
	go func() { log.Println("quit:", <-quit); mainthread.Start(qt.QCoreApplication_Quit) }()

	qt.QGuiApplication_Exec()
	log.Println("exit")
}

// silicaApplication makes Keel's application from os.Args (kept for the program's life, as
// Qt keeps argc and argv).
func silicaApplication() {
	argc := (*C.int)(C.malloc(C.size_t(unsafe.Sizeof(C.int(0)))))
	*argc = C.int(len(os.Args))
	argv := (**C.char)(C.malloc(C.size_t(len(os.Args)+1) * C.size_t(unsafe.Sizeof(uintptr(0)))))
	args := unsafe.Slice(argv, len(os.Args)+1)
	for i, a := range os.Args {
		args[i] = C.CString(a)
	}
	args[len(os.Args)] = nil
	C.silica_application(argc, argv)
}
