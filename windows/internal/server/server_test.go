package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/xyz-26/FlClashRuleManager/windows/internal/core"
)

func TestServerEndpointsAndCSRFGuard(t *testing.T) {
	tmp := t.TempDir()
	rs := core.NewRuleStore(tmp, "", "", false)
	ps := core.NewNodeProbeStore(tmp, nil)
	srv := New(rs, ps, nil, "0.1.0-test", nil)
	handler := srv.Handler()

	// 1. CSRF host check rejects external Host
	req := httptest.NewRequest(http.MethodGet, "http://evil.example/api/state", nil)
	req.Host = "evil.example"
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for foreign Host, got %d", rec.Code)
	}

	// 1b. Sec-Fetch-Site cross-site is rejected, same-origin succeeds
	req = httptest.NewRequest(http.MethodGet, "http://127.0.0.1:17899/api/state", nil)
	req.Header.Set("Sec-Fetch-Site", "cross-site")
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for cross-site Sec-Fetch-Site, got %d", rec.Code)
	}
	req = httptest.NewRequest(http.MethodGet, "http://127.0.0.1:17899/api/state", nil)
	req.Header.Set("Sec-Fetch-Site", "same-origin")
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for same-origin Sec-Fetch-Site, got %d", rec.Code)
	}

	// 2. GET /api/state succeeds on loopback
	req = httptest.NewRequest(http.MethodGet, "http://127.0.0.1:17899/api/state", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec.Code)
	}

	// 3. POST /api/rules/app validates and creates rule
	payload, _ := json.Marshal(core.AppRule{
		DisplayName: "Chrome",
		MatchMode:   core.MatchProcessName,
		Content:     "chrome.exe",
		Target:      "DIRECT",
		Enabled:     true,
	})
	req = httptest.NewRequest(http.MethodPost, "http://127.0.0.1:17899/api/rules/app", bytes.NewReader(payload))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}

	// 4. Invalid rule returns 400
	badPayload, _ := json.Marshal(core.AppRule{
		DisplayName: "Bad",
		MatchMode:   core.MatchProcessNameRegex,
		Content:     "[unclosed",
		Target:      "DIRECT",
		Enabled:     true,
	})
	req = httptest.NewRequest(http.MethodPost, "http://127.0.0.1:17899/api/rules/app", bytes.NewReader(badPayload))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for bad regex, got %d", rec.Code)
	}

	// 5. Preset endpoint
	req = httptest.NewRequest(http.MethodPost, "http://127.0.0.1:17899/api/presets/tailscale", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for preset, got %d", rec.Code)
	}

	// 6. Export strips secret
	rs.UpdateControllerSettings("http://127.0.0.1:9090", "top-secret")
	req = httptest.NewRequest(http.MethodGet, "http://127.0.0.1:17899/api/config/export", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for export, got %d", rec.Code)
	}
	if bytes.Contains(rec.Body.Bytes(), []byte("top-secret")) {
		t.Fatal("export leaked controller secret")
	}

	// 7. POST /api/autobind synchronously sets isBinding=true in the 202 response
	req = httptest.NewRequest(http.MethodPost, "http://127.0.0.1:17899/api/autobind", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("expected 202 for autobind, got %d", rec.Code)
	}
	var bindResp FullStateResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &bindResp); err != nil {
		t.Fatalf("failed to decode autobind response: %v", err)
	}
	if !bindResp.Rule.IsBinding {
		t.Fatal("expected rule.isBinding=true synchronously in /api/autobind 202 response")
	}
	// Wait for the background bind goroutine to finish so t.TempDir() cleanup never races it.
	for i := 0; i < 40; i++ {
		if !rs.Snapshot().IsBinding {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
}
