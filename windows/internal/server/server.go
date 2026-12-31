package server

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"net"
	"net/http"
	"net/url"
	"os"
	"path"
	"runtime"
	"strings"
	"time"

	"github.com/xyz-26/FlClashRuleManager/windows/internal/core"
	"github.com/xyz-26/FlClashRuleManager/windows/internal/tray"
)

type Server struct {
	ruleStore  *core.RuleStore
	probeStore *core.NodeProbeStore
	uiFS       fs.FS
	version    string
	openDirFn  func(string) error
	mux        *http.ServeMux
}

type FullStateResponse struct {
	Version  string                      `json:"version"`
	Platform string                      `json:"platform"`
	Arch     string                      `json:"arch"`
	Rule     core.RuleStoreSnapshot      `json:"rule"`
	Probe    core.NodeProbeStoreSnapshot `json:"probe"`
}

func New(ruleStore *core.RuleStore, probeStore *core.NodeProbeStore, uiFS fs.FS, version string, openDirFn func(string) error) *Server {
	s := &Server{
		ruleStore:  ruleStore,
		probeStore: probeStore,
		uiFS:       uiFS,
		version:    version,
		openDirFn:  openDirFn,
		mux:        http.NewServeMux(),
	}
	s.routes()
	return s
}

func (s *Server) Handler() http.Handler {
	return s.loopbackGuard(s.mux)
}

func isLoopbackHost(hostPort string) bool {
	if hostPort == "" {
		return false
	}
	host := hostPort
	if h, _, err := net.SplitHostPort(hostPort); err == nil {
		host = h
	}
	host = strings.Trim(strings.ToLower(host), "[]")
	return host == "127.0.0.1" || host == "localhost" || host == "::1"
}

func (s *Server) loopbackGuard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !isLoopbackHost(r.Host) {
			http.Error(w, "forbidden host", http.StatusForbidden)
			return
		}
		if origin := r.Header.Get("Origin"); origin != "" {
			if u, err := url.Parse(origin); err != nil || !isLoopbackHost(u.Host) {
				http.Error(w, "forbidden origin", http.StatusForbidden)
				return
			}
		}
		if sfs := strings.ToLower(strings.TrimSpace(r.Header.Get("Sec-Fetch-Site"))); sfs != "" && sfs != "same-origin" && sfs != "same-site" && sfs != "none" {
			http.Error(w, "forbidden cross-site request", http.StatusForbidden)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		next.ServeHTTP(w, r)
	})
}

func (s *Server) writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func (s *Server) writeError(w http.ResponseWriter, status int, msg string) {
	s.writeJSON(w, status, map[string]any{"error": msg})
}

func (s *Server) fullState() FullStateResponse {
	return FullStateResponse{
		Version:  s.version,
		Platform: runtime.GOOS,
		Arch:     runtime.GOARCH,
		Rule:     s.ruleStore.Snapshot(),
		Probe:    s.probeStore.Snapshot(),
	}
}

func (s *Server) decodeBody(r *http.Request, dst any) error {
	defer r.Body.Close()
	return json.NewDecoder(io.LimitReader(r.Body, 8*1024*1024)).Decode(dst)
}

func (s *Server) routes() {
	s.mux.HandleFunc("GET /api/health", func(w http.ResponseWriter, r *http.Request) {
		s.writeJSON(w, http.StatusOK, map[string]any{"ok": true, "app": "FlClashRuleManager", "version": s.version})
	})

	s.mux.HandleFunc("GET /api/state", func(w http.ResponseWriter, r *http.Request) {
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("GET /api/artifacts/preview", func(w http.ResponseWriter, r *http.Request) {
		s.writeJSON(w, http.StatusOK, s.ruleStore.PreviewArtifacts())
	})

	s.mux.HandleFunc("POST /api/open-data-dir", func(w http.ResponseWriter, r *http.Request) {
		_ = os.MkdirAll(s.ruleStore.DataDirectory(), 0o755)
		if s.openDirFn != nil {
			if err := s.openDirFn(s.ruleStore.DataDirectory()); err != nil {
				s.writeError(w, http.StatusInternalServerError, err.Error())
				return
			}
		}
		s.writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	})

	s.mux.HandleFunc("POST /api/status/clear", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Scope string `json:"scope"`
		}
		_ = s.decodeBody(r, &body)
		if body.Scope == "probe" {
			s.probeStore.SetStatus("", false)
		} else {
			s.ruleStore.SetStatus("", false)
		}
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Controller operations
	s.mux.HandleFunc("POST /api/controller/refresh", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			ShowStatus bool `json:"showStatus"`
		}
		_ = s.decodeBody(r, &body)
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		s.ruleStore.RefreshControllerState(ctx, body.ShowStatus)
		s.probeStore.RefreshContext(ctx, s.ruleStore)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/controller/settings", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			URL    string `json:"url"`
			Secret string `json:"secret"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.ruleStore.UpdateControllerSettings(body.URL, body.Secret)
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		s.ruleStore.RefreshControllerState(ctx, true)
		s.probeStore.RefreshContext(ctx, s.ruleStore)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/controller/sync-from-flclash", func(w http.ResponseWriter, r *http.Request) {
		ok := s.ruleStore.SyncControllerFromFlClash()
		if ok {
			ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
			defer cancel()
			s.ruleStore.RefreshControllerState(ctx, true)
			s.probeStore.RefreshContext(ctx, s.ruleStore)
		}
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/controller/close-affected-toggle", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Enabled bool `json:"enabled"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.ruleStore.SetCloseAffectedConnectionsOnApply(body.Enabled)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/controller/find-process-mode", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Mode string `json:"mode"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := s.ruleStore.SetFindProcessMode(ctx, body.Mode); err != nil {
			s.writeError(w, http.StatusBadGateway, err.Error())
			return
		}
		s.probeStore.RefreshContext(ctx, s.ruleStore)
		s.ruleStore.RefreshConnections(ctx)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Apply / Bind / Unbind
	s.mux.HandleFunc("POST /api/apply", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		defer cancel()
		s.ruleStore.ApplyAndHotReload(ctx)
		s.probeStore.RefreshContext(ctx, s.ruleStore)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/expand-slots-and-rebind", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.StartExpandNodeSlotsAndRebind(60*time.Second, func(ctx context.Context) {
			s.probeStore.RefreshContext(ctx, s.ruleStore)
		})
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/autobind", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.StartAutoBind(60*time.Second, func(ctx context.Context) {
			s.probeStore.RefreshContext(ctx, s.ruleStore)
		})
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/unbind", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.StartUnbind(60*time.Second, func(ctx context.Context) {
			s.probeStore.RefreshContext(ctx, s.ruleStore)
		})
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	// Apps
	s.mux.HandleFunc("GET /api/apps", func(w http.ResponseWriter, r *http.Request) {
		s.writeJSON(w, http.StatusOK, s.ruleStore.Snapshot().InstalledApps)
	})

	s.mux.HandleFunc("POST /api/apps/refresh", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.RefreshInstalledApps()
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/dialog/pick-path", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Kind string `json:"kind"`
		}
		_ = s.decodeBody(r, &body)
		if body.Kind == "folder" {
			folder, cancelled, err := tray.PickFolder()
			if err != nil {
				s.writeError(w, http.StatusInternalServerError, err.Error())
				return
			}
			paths := []string{}
			if !cancelled && folder != "" {
				paths = []string{folder}
			}
			s.writeJSON(w, http.StatusOK, map[string]any{"paths": paths, "cancelled": cancelled})
			return
		}
		paths, cancelled, err := tray.PickFiles()
		if err != nil {
			s.writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		if paths == nil {
			paths = []string{}
		}
		s.writeJSON(w, http.StatusOK, map[string]any{"paths": paths, "cancelled": cancelled})
	})

	s.mux.HandleFunc("POST /api/rules/app/from-paths", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Paths     []string          `json:"paths"`
			Target    string            `json:"target"`
			MatchMode core.AppMatchMode `json:"matchMode"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		var rules []core.AppRule
		for _, raw := range body.Paths {
			cleaned := core.CleanPastedPath(raw)
			if cleaned == "" {
				continue
			}
			rule, err := core.BuildAppRuleFromPath(cleaned, body.MatchMode, body.Target)
			if err != nil {
				s.writeError(w, http.StatusBadRequest, err.Error())
				return
			}
			if errs := core.ValidateAppRule(rule); len(errs) > 0 {
				s.writeJSON(w, http.StatusBadRequest, map[string]any{"error": strings.Join(errs, "；"), "errors": errs})
				return
			}
			rules = append(rules, rule)
		}
		if len(rules) == 0 {
			s.writeError(w, http.StatusBadRequest, "请输入或选择至少一个有效路径")
			return
		}
		s.ruleStore.AddAppRules(rules)
		s.ruleStore.SetStatus(fmt.Sprintf("已按路径添加 %d 条应用规则，点击「应用并热更新」生效", len(rules)), false)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// App Rules CRUD
	s.mux.HandleFunc("POST /api/rules/app", func(w http.ResponseWriter, r *http.Request) {
		var rule core.AppRule
		if err := s.decodeBody(r, &rule); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		if errs := core.ValidateAppRule(rule); len(errs) > 0 {
			s.writeJSON(w, http.StatusBadRequest, map[string]any{"error": strings.Join(errs, "；"), "errors": errs})
			return
		}
		s.ruleStore.AddAppRule(rule)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/rules/app/batch", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Rules []core.AppRule `json:"rules"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		for _, rule := range body.Rules {
			if errs := core.ValidateAppRule(rule); len(errs) > 0 {
				s.writeJSON(w, http.StatusBadRequest, map[string]any{"error": strings.Join(errs, "；"), "errors": errs})
				return
			}
		}
		s.ruleStore.AddAppRules(body.Rules)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("PUT /api/rules/app/{id}", func(w http.ResponseWriter, r *http.Request) {
		var rule core.AppRule
		if err := s.decodeBody(r, &rule); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		rule.ID = r.PathValue("id")
		if errs := core.ValidateAppRule(rule); len(errs) > 0 {
			s.writeJSON(w, http.StatusBadRequest, map[string]any{"error": strings.Join(errs, "；"), "errors": errs})
			return
		}
		s.ruleStore.UpdateAppRule(rule)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("DELETE /api/rules/app/{id}", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.DeleteAppRule(r.PathValue("id"))
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/rules/app/{id}/toggle", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.ToggleAppRule(r.PathValue("id"))
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// General Rules CRUD
	s.mux.HandleFunc("POST /api/rules/general", func(w http.ResponseWriter, r *http.Request) {
		var rule core.GeneralRule
		if err := s.decodeBody(r, &rule); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		if errs := core.ValidateGeneralRule(rule); len(errs) > 0 {
			s.writeJSON(w, http.StatusBadRequest, map[string]any{"error": strings.Join(errs, "；"), "errors": errs})
			return
		}
		s.ruleStore.AddGeneralRule(rule)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("PUT /api/rules/general/{id}", func(w http.ResponseWriter, r *http.Request) {
		var rule core.GeneralRule
		if err := s.decodeBody(r, &rule); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		rule.ID = r.PathValue("id")
		if errs := core.ValidateGeneralRule(rule); len(errs) > 0 {
			s.writeJSON(w, http.StatusBadRequest, map[string]any{"error": strings.Join(errs, "；"), "errors": errs})
			return
		}
		s.ruleStore.UpdateGeneralRule(rule)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("DELETE /api/rules/general/{id}", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.DeleteGeneralRule(r.PathValue("id"))
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/rules/general/{id}/toggle", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.ToggleGeneralRule(r.PathValue("id"))
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/rules/undo", func(w http.ResponseWriter, r *http.Request) {
		s.ruleStore.UndoLastDelete()
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/rules/validate", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Kind    string            `json:"kind"`
			App     *core.AppRule     `json:"app,omitempty"`
			General *core.GeneralRule `json:"general,omitempty"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		var errs []string
		if body.Kind == "app" && body.App != nil {
			errs = core.ValidateAppRule(*body.App)
		} else if body.Kind == "general" && body.General != nil {
			errs = core.ValidateGeneralRule(*body.General)
		}
		if errs == nil {
			errs = []string{}
		}
		s.writeJSON(w, http.StatusOK, map[string]any{"valid": len(errs) == 0, "errors": errs})
	})

	// Presets
	s.mux.HandleFunc("POST /api/presets/{name}", func(w http.ResponseWriter, r *http.Request) {
		switch r.PathValue("name") {
		case "tailscale":
			s.ruleStore.AddPresetTailscaleDirect()
		case "easytier":
			s.ruleStore.AddPresetEasyTierDirect()
		case "lan":
			s.ruleStore.AddPresetLANDirect()
		case "quic":
			s.ruleStore.AddPresetBlockQUIC()
		default:
			s.writeError(w, http.StatusBadRequest, "未知预设："+r.PathValue("name"))
			return
		}
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Bucket order
	s.mux.HandleFunc("POST /api/buckets/move", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Target string `json:"target"`
			Delta  int    `json:"delta"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.ruleStore.MoveBucket(body.Target, body.Delta)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Import / Export
	s.mux.HandleFunc("GET /api/config/export", func(w http.ResponseWriter, r *http.Request) {
		includeSecret := r.URL.Query().Get("includeSecret") == "true"
		data, err := s.ruleStore.ExportConfigData(includeSecret)
		if err != nil {
			s.writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Content-Disposition", `attachment; filename="rules.json"`)
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
	})

	s.mux.HandleFunc("POST /api/config/import", func(w http.ResponseWriter, r *http.Request) {
		defer r.Body.Close()
		data, err := io.ReadAll(io.LimitReader(r.Body, 8*1024*1024))
		if err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		if err := s.ruleStore.ImportConfig(data); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Connections
	s.mux.HandleFunc("GET /api/connections", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		s.ruleStore.RefreshConnections(ctx)
		s.writeJSON(w, http.StatusOK, s.ruleStore.Snapshot().Connections)
	})

	s.mux.HandleFunc("DELETE /api/connections/{id}", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := s.ruleStore.CloseConnection(ctx, r.PathValue("id")); err != nil {
			s.writeError(w, http.StatusBadGateway, err.Error())
			return
		}
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("DELETE /api/connections", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := s.ruleStore.CloseAllConnections(ctx); err != nil {
			s.writeError(w, http.StatusBadGateway, err.Error())
			return
		}
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Node Probe operations
	s.mux.HandleFunc("POST /api/probe/refresh", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		s.probeStore.RefreshContext(ctx, s.ruleStore)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/drift", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.StartDriftCheck(s.ruleStore)
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/ai", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.StartAIProbes(s.ruleStore)
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/detailed", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.StartDetailedCheck(s.ruleStore)
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/batch", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Nodes    []string `json:"nodes"`
			Detailed bool     `json:"detailed"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.probeStore.StartBucketBatch(body.Nodes, body.Detailed, s.ruleStore)
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/cancel", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.CancelRunningProbes()
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/cache/clear", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.ClearCache()
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/config/reload", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.ReloadDriftConfig()
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/config/reset", func(w http.ResponseWriter, r *http.Request) {
		_ = s.probeStore.ResetDriftConfig()
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/proxy-override", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			ProxyURL string `json:"proxyURL"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.probeStore.SetProxyOverride(body.ProxyURL, s.ruleStore)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/engine/download", func(w http.ResponseWriter, r *http.Request) {
		s.probeStore.StartDownloadEngine(s.ruleStore)
		s.writeJSON(w, http.StatusAccepted, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/engine/rollback", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		_ = s.probeStore.RollbackEngine(ctx)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	s.mux.HandleFunc("POST /api/probe/engine/custom-path", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Path string `json:"path"`
		}
		if err := s.decodeBody(r, &body); err != nil {
			s.writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		s.probeStore.SetCustomEnginePath(ctx, body.Path, s.ruleStore)
		s.writeJSON(w, http.StatusOK, s.fullState())
	})

	// Static SPA handler
	s.mux.HandleFunc("/", s.serveStatic)
}

func (s *Server) serveStatic(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		s.writeError(w, http.StatusNotFound, fmt.Sprintf("unknown endpoint: %s", r.URL.Path))
		return
	}
	if s.uiFS == nil {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_, _ = w.Write([]byte("FlClashRuleManager API is running (UI bundle not embedded)."))
		return
	}
	cleanPath := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
	if cleanPath == "" || cleanPath == "." {
		cleanPath = "index.html"
	}
	if info, err := fs.Stat(s.uiFS, cleanPath); err == nil && !info.IsDir() {
		http.FileServer(http.FS(s.uiFS)).ServeHTTP(w, r)
		return
	}
	// SPA fallback to index.html
	data, err := fs.ReadFile(s.uiFS, "index.html")
	if err != nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}
