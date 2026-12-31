package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"syscall"
	"time"

	"github.com/xyz-26/FlClashRuleManager/windows/internal/core"
	"github.com/xyz-26/FlClashRuleManager/windows/internal/server"
	"github.com/xyz-26/FlClashRuleManager/windows/internal/tray"
	"github.com/xyz-26/FlClashRuleManager/windows/internal/ui"
)

var Version = "0.2.0-dev"

type serverLockFile struct {
	URL string `json:"url"`
	PID int    `json:"pid"`
}

func tryReuseExisting(lockPath string) (string, bool) {
	data, err := os.ReadFile(lockPath)
	if err != nil {
		return "", false
	}
	var lock serverLockFile
	if err := json.Unmarshal(data, &lock); err != nil || lock.URL == "" {
		return "", false
	}
	client := &http.Client{Timeout: 600 * time.Millisecond}
	resp, err := client.Get(lock.URL + "/api/health")
	if err != nil {
		return "", false
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusOK {
		return lock.URL, true
	}
	return "", false
}

func listenLoopback(preferredPort int) (net.Listener, int, error) {
	if preferredPort > 0 {
		ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", preferredPort))
		if err == nil {
			return ln, ln.Addr().(*net.TCPAddr).Port, nil
		}
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, 0, err
	}
	return ln, ln.Addr().(*net.TCPAddr).Port, nil
}

func main() {
	var (
		port        = flag.Int("port", 17899, "Preferred loopback HTTP port")
		noBrowser   = flag.Bool("no-browser", false, "Run headless without opening browser or tray icon")
		dataDir     = flag.String("data-dir", "", "Override FlClashRuleManager data directory")
		flClashDir  = flag.String("flclash-dir", "", "Override FlClash data directory")
		flClashExe  = flag.String("flclash-exe", "", "Override FlClash.exe path")
		showVersion = flag.Bool("version", false, "Print version and exit")
	)
	flag.Parse()

	if *showVersion {
		fmt.Printf("FlClashRuleManager %s (%s/%s)\n", Version, runtime.GOOS, runtime.GOARCH)
		return
	}

	resolvedDataDir := *dataDir
	if resolvedDataDir == "" {
		resolvedDataDir = core.DefaultDataDir()
	}
	if err := os.MkdirAll(resolvedDataDir, 0o755); err != nil {
		log.Fatalf("create data dir: %v", err)
	}

	lockPath := filepath.Join(resolvedDataDir, "server.json")
	if existingURL, alive := tryReuseExisting(lockPath); alive {
		if !*noBrowser {
			_ = tray.OpenURL(existingURL)
		}
		fmt.Printf("Already running at %s\n", existingURL)
		return
	}

	ln, actualPort, err := listenLoopback(*port)
	if err != nil {
		log.Fatalf("listen loopback: %v", err)
	}
	baseURL := fmt.Sprintf("http://127.0.0.1:%d", actualPort)

	lockData, _ := json.Marshal(serverLockFile{URL: baseURL, PID: os.Getpid()})
	_ = os.WriteFile(lockPath, lockData, 0o600)
	defer os.Remove(lockPath)

	ruleStore := core.NewRuleStore(resolvedDataDir, *flClashDir, *flClashExe, true)
	probeStore := core.NewNodeProbeStore(resolvedDataDir, nil)

	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		ruleStore.RefreshControllerState(ctx, false)
		probeStore.RefreshContext(ctx, ruleStore)
	}()

	uiFS, err := ui.FS()
	if err != nil {
		log.Fatalf("load embedded ui: %v", err)
	}

	srv := server.New(ruleStore, probeStore, uiFS, Version, tray.OpenDirectory)
	httpServer := &http.Server{
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		if err := httpServer.Serve(ln); err != nil && err != http.ErrServerClosed {
			log.Printf("http server error: %v", err)
		}
	}()

	fmt.Printf("FlClashRuleManager %s running at %s\n", Version, baseURL)

	shutdownCh := make(chan struct{}, 1)
	triggerShutdown := func() {
		select {
		case shutdownCh <- struct{}{}:
		default:
		}
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, os.Interrupt, syscall.SIGTERM)
	go func() {
		<-sigCh
		triggerShutdown()
	}()

	if !*noBrowser {
		_ = tray.OpenURL(baseURL)
		if runtime.GOOS == "windows" {
			go func() {
				_ = tray.Run("FlClashRuleManager", tray.Callbacks{
					OnOpenUI:   func() { _ = tray.OpenURL(baseURL) },
					OnOpenData: func() { _ = tray.OpenDirectory(resolvedDataDir) },
					OnQuit:     triggerShutdown,
				})
			}()
		}
	}

	defer tray.Cleanup()
	<-shutdownCh
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	_ = httpServer.Shutdown(ctx)
}
