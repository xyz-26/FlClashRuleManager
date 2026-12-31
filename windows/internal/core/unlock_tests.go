package core

import (
	"context"
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"time"
)

type ProbeEngineAdapter interface {
	EngineName() string
	RunAIProbes(ctx context.Context, enginePath, proxyURL string, timeoutSeconds int) (results []AIVendorProbeResult, rawOutput string, envelopeError *string, err error)
}

type UnlockTestsAdapter struct{}

func (UnlockTestsAdapter) EngineName() string { return "oneclickvirt/UnlockTests" }

type wireEnvelope struct {
	SchemaVersion *string      `json:"schema_version"`
	Results       []wireResult `json:"results"`
	Error         *string      `json:"error"`
}

type wireResult struct {
	Name       *string `json:"name"`
	Status     *string `json:"status"`
	Region     *string `json:"region"`
	Info       *string `json:"info"`
	UnlockType *string `json:"unlock_type"`
	Error      *string `json:"error"`
	IPVersion  *string `json:"ip_version"`
}

func BuildUnlockTestsArguments(proxyURL string, timeoutSeconds int) []string {
	if timeoutSeconds < 10 {
		timeoutSeconds = 10
	}
	args := []string{"-region", "21", "-m", "4", "-json", "-timeout", fmt.Sprintf("%ds", timeoutSeconds)}
	trimmed := strings.TrimSpace(proxyURL)
	if trimmed != "" {
		if strings.HasPrefix(strings.ToLower(trimmed), "socks") {
			args = append(args, "-socks-proxy", trimmed)
		} else {
			args = append(args, "-http-proxy", trimmed)
		}
	}
	return args
}

func MapUnlockTestsStatus(raw string) AIVendorProbeStatus {
	normalized := strings.ToLower(strings.TrimSpace(raw))
	if normalized == "" {
		return AIStatusUnknown
	}
	switch normalized {
	case "yes", "ok", "available", "unlocked":
		return AIStatusYes
	case "no", "unavailable", "unsupported":
		return AIStatusNo
	case "banned", "blocked", "forbidden":
		return AIStatusBanned
	case "restricted", "limited":
		return AIStatusRestricted
	case "ratelimited", "rate_limited", "rate limited", "429":
		return AIStatusRateLimited
	case "timeout", "networkerr", "network_err", "network error", "err", "error", "unexpected":
		return AIStatusNetworkError
	default:
		if strings.Contains(normalized, "ban") || strings.Contains(normalized, "block") {
			return AIStatusBanned
		}
		if strings.Contains(normalized, "rate") {
			return AIStatusRateLimited
		}
		if strings.Contains(normalized, "timeout") || strings.Contains(normalized, "network") {
			return AIStatusNetworkError
		}
		if strings.Contains(normalized, "restrict") {
			return AIStatusRestricted
		}
		return AIStatusUnknown
	}
}

func ParseUnlockTestsJSON(rawOutput string) ([]AIVendorProbeResult, *string, error) {
	trimmed := strings.TrimSpace(rawOutput)
	if trimmed == "" {
		return nil, nil, fmt.Errorf("无法解析检测引擎输出：输出为空")
	}
	objIdx := strings.IndexByte(trimmed, '{')
	arrIdx := strings.IndexByte(trimmed, '[')
	start := -1
	if objIdx >= 0 && arrIdx >= 0 {
		if objIdx < arrIdx {
			start = objIdx
		} else {
			start = arrIdx
		}
	} else if objIdx >= 0 {
		start = objIdx
	} else if arrIdx >= 0 {
		start = arrIdx
	} else {
		return nil, nil, fmt.Errorf("无法解析检测引擎输出：未找到 JSON 内容")
	}
	slice := []byte(trimmed[start:])

	var env wireEnvelope
	if err := json.Unmarshal(slice, &env); err == nil && env.Results != nil {
		return mapWireResults(env.Results), env.Error, nil
	}
	var arr []wireResult
	if err := json.Unmarshal(slice, &arr); err == nil {
		return mapWireResults(arr), nil, nil
	}
	return nil, nil, fmt.Errorf("无法解析检测引擎输出：JSON 结构与预期不符")
}

func mapWireResults(items []wireResult) []AIVendorProbeResult {
	out := make([]AIVendorProbeResult, 0, len(items))
	for i, it := range items {
		name := fmt.Sprintf("Unknown-%d", i)
		if it.Name != nil && strings.TrimSpace(*it.Name) != "" {
			name = strings.TrimSpace(*it.Name)
		}
		statusRaw := ""
		if it.Status != nil {
			statusRaw = *it.Status
		}
		var regionPtr *string
		if it.Region != nil {
			r := strings.ToUpper(strings.TrimSpace(*it.Region))
			if r != "" {
				regionPtr = strPtr(r)
			}
		}
		var ipVerPtr *string
		ipVerKey := "v4"
		if it.IPVersion != nil {
			v := strings.TrimSpace(*it.IPVersion)
			if v != "" {
				ipVerPtr = strPtr(v)
				ipVerKey = v
			}
		}
		trimOpt := func(p *string) *string {
			if p == nil {
				return nil
			}
			v := strings.TrimSpace(*p)
			if v == "" {
				return nil
			}
			return strPtr(v)
		}
		out = append(out, AIVendorProbeResult{
			ID:         fmt.Sprintf("%s|%s|%d", strings.ToLower(name), ipVerKey, i),
			Name:       name,
			Status:     MapUnlockTestsStatus(statusRaw),
			Region:     regionPtr,
			UnlockType: trimOpt(it.UnlockType),
			Info:       trimOpt(it.Info),
			Error:      trimOpt(it.Error),
			IPVersion:  ipVerPtr,
		})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Status.IsHealthy() != out[j].Status.IsHealthy() {
			return !out[i].Status.IsHealthy()
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out
}

func (UnlockTestsAdapter) RunAIProbes(ctx context.Context, enginePath, proxyURL string, timeoutSeconds int) ([]AIVendorProbeResult, string, *string, error) {
	if timeoutSeconds <= 0 {
		timeoutSeconds = 45
	}
	args := BuildUnlockTestsArguments(proxyURL, timeoutSeconds)
	procTimeout := time.Duration(timeoutSeconds+15) * time.Second
	if procTimeout < 15*time.Second {
		procTimeout = 15 * time.Second
	}
	code, stdout, stderr, err := RunEngineProcess(ctx, enginePath, args, procTimeout)
	if err != nil {
		return nil, stdout, nil, fmt.Errorf("检测引擎执行失败：%w", err)
	}
	if results, envErr, parseErr := ParseUnlockTestsJSON(stdout); parseErr == nil && len(results) > 0 {
		return results, stdout, envErr, nil
	}
	detail := strings.TrimSpace(stderr)
	if detail == "" {
		detail = strings.TrimSpace(stdout)
	}
	if detail == "" {
		detail = fmt.Sprintf("exit %d", code)
	}
	if len(detail) > 400 {
		detail = detail[:400]
	}
	return nil, stdout, nil, fmt.Errorf("检测引擎执行失败：%s", detail)
}
