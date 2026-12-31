package core

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
)

type ClashControllerClient struct {
	BaseURL string
	Secret  string
	client  *http.Client
}

var (
	proxyGroupTypes = map[string]bool{
		"selector": true, "urltest": true, "fallback": true, "loadbalance": true, "relay": true,
	}
	proxyIgnoredTypes = map[string]bool{
		"compatible": true, "direct": true, "pass": true, "passrule": true, "reject": true, "rejectdrop": true,
	}
	proxyIgnoredNames = map[string]bool{
		"GLOBAL": true, "DIRECT": true, "REJECT": true, "REJECT-DROP": true, "PASS": true, "COMPATIBLE": true,
	}
)

func NewClashControllerClient(baseURL, secret string, timeout time.Duration) *ClashControllerClient {
	if timeout <= 0 {
		timeout = 3 * time.Second
	}
	return &ClashControllerClient{
		BaseURL: strings.TrimRight(strings.TrimSpace(baseURL), "/"),
		Secret:  strings.TrimSpace(secret),
		client: &http.Client{
			Timeout:   timeout,
			Transport: &http.Transport{Proxy: nil},
		},
	}
}

func (c *ClashControllerClient) do(ctx context.Context, method, path string, body any) ([]byte, error) {
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	parsed, err := url.Parse(c.BaseURL + path)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") {
		return nil, fmt.Errorf("外部控制器地址无效：%s%s", c.BaseURL, path)
	}
	var reader io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		reader = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, parsed.String(), reader)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if c.Secret != "" {
		req.Header.Set("Authorization", "Bearer "+c.Secret)
	}
	resp, err := c.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		msg := strings.TrimSpace(string(data))
		if msg == "" {
			return nil, fmt.Errorf("请求失败（HTTP %d）", resp.StatusCode)
		}
		return nil, fmt.Errorf("请求失败（HTTP %d）：%s", resp.StatusCode, msg)
	}
	return data, nil
}

func (c *ClashControllerClient) FetchVersion(ctx context.Context) (string, error) {
	data, err := c.do(ctx, http.MethodGet, "/version", nil)
	if err != nil {
		return "", err
	}
	var obj map[string]any
	if err := json.Unmarshal(data, &obj); err != nil {
		return "", fmt.Errorf("无法解析 FlClash 返回的数据")
	}
	if v, ok := obj["version"].(string); ok && v != "" {
		return v, nil
	}
	return "unknown", nil
}

func jsonInt(v any) int {
	switch n := v.(type) {
	case float64:
		return int(n)
	case int:
		return n
	case string:
		i, _ := strconv.Atoi(n)
		return i
	default:
		return 0
	}
}

func jsonInt64(v any) int64 {
	switch n := v.(type) {
	case float64:
		return int64(n)
	case int64:
		return n
	case int:
		return int64(n)
	case string:
		i, _ := strconv.ParseInt(n, 10, 64)
		return i
	default:
		return 0
	}
}

func jsonStringSlice(v any) []string {
	arr, ok := v.([]any)
	if !ok {
		return []string{}
	}
	out := make([]string, 0, len(arr))
	for _, item := range arr {
		if s, ok := item.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

func (c *ClashControllerClient) FetchRuntimeInfo(ctx context.Context) (*ClashRuntimeInfo, error) {
	cfgData, err := c.do(ctx, http.MethodGet, "/configs", nil)
	if err != nil {
		return nil, err
	}
	prxData, err := c.do(ctx, http.MethodGet, "/proxies", nil)
	if err != nil {
		return nil, err
	}
	var cfgObj map[string]any
	var prxObj struct {
		Proxies map[string]map[string]any `json:"proxies"`
	}
	if err := json.Unmarshal(cfgData, &cfgObj); err != nil {
		return nil, fmt.Errorf("无法解析 FlClash /configs 响应")
	}
	if err := json.Unmarshal(prxData, &prxObj); err != nil || prxObj.Proxies == nil {
		return nil, fmt.Errorf("无法解析 FlClash /proxies 响应")
	}
	proxies := prxObj.Proxies

	mode, _ := cfgObj["mode"].(string)
	if mode == "" {
		mode = "unknown"
	}
	findProcessMode, _ := cfgObj["find-process-mode"].(string)
	mixedPort := jsonInt(cfgObj["mixed-port"])
	httpPort := jsonInt(cfgObj["port"])
	socksPort := jsonInt(cfgObj["socks-port"])

	var startGroup string
	if strings.EqualFold(mode, "global") {
		if _, ok := proxies["GLOBAL"]; ok {
			startGroup = "GLOBAL"
		}
	} else {
		names := make([]string, 0, len(proxies))
		for name := range proxies {
			names = append(names, name)
		}
		sort.Slice(names, func(i, j int) bool {
			return strings.ToLower(names[i]) < strings.ToLower(names[j])
		})
		for _, name := range names {
			if proxyIgnoredNames[name] || IsInternalGroup(name) {
				continue
			}
			info := proxies[name]
			t, _ := info["type"].(string)
			now, _ := info["now"].(string)
			if strings.EqualFold(t, "selector") && now != "" {
				startGroup = name
				break
			}
		}
		if startGroup == "" {
			if _, ok := proxies["GLOBAL"]; ok {
				startGroup = "GLOBAL"
			}
		}
	}

	chain := []string{}
	visited := map[string]bool{}
	current := startGroup
	for current != "" && len(chain) < 8 && !visited[current] {
		visited[current] = true
		chain = append(chain, current)
		info, ok := proxies[current]
		if !ok {
			break
		}
		next, _ := info["now"].(string)
		current = next
	}
	activeNode := ""
	if len(chain) > 0 {
		activeNode = chain[len(chain)-1]
	}

	return &ClashRuntimeInfo{
		Mode:            mode,
		FindProcessMode: findProcessMode,
		MixedPort:       mixedPort,
		HTTPPort:        httpPort,
		SocksPort:       socksPort,
		ActiveExitChain: chain,
		ActiveNodeName:  activeNode,
	}, nil
}

func (c *ClashControllerClient) SetFindProcessMode(ctx context.Context, mode string) error {
	_, err := c.do(ctx, http.MethodPatch, "/configs", map[string]string{"find-process-mode": mode})
	return err
}

func (c *ClashControllerClient) FetchProxyTargets(ctx context.Context) (ProxyTargets, error) {
	data, err := c.do(ctx, http.MethodGet, "/proxies", nil)
	if err != nil {
		return ProxyTargets{Groups: []string{}, Nodes: []string{}}, err
	}
	var prxObj struct {
		Proxies map[string]map[string]any `json:"proxies"`
	}
	if err := json.Unmarshal(data, &prxObj); err != nil || prxObj.Proxies == nil {
		return ProxyTargets{Groups: []string{}, Nodes: []string{}}, fmt.Errorf("无法解析 FlClash 返回的数据")
	}

	groups := []string{}
	nodes := []string{}
	for name, info := range prxObj.Proxies {
		if proxyIgnoredNames[name] || IsInternalGroup(name) {
			continue
		}
		t, _ := info["type"].(string)
		tl := strings.ToLower(t)
		if proxyIgnoredTypes[tl] {
			continue
		}
		all := jsonStringSlice(info["all"])
		if proxyGroupTypes[tl] || len(all) > 0 {
			groups = append(groups, name)
		} else {
			nodes = append(nodes, name)
		}
	}
	sort.Slice(groups, func(i, j int) bool { return strings.ToLower(groups[i]) < strings.ToLower(groups[j]) })
	sort.Slice(nodes, func(i, j int) bool { return strings.ToLower(nodes[i]) < strings.ToLower(nodes[j]) })
	return ProxyTargets{Groups: groups, Nodes: nodes}, nil
}

func (c *ClashControllerClient) FetchProxyGroupDetails(ctx context.Context) ([]ProxyGroupDetail, []int, error) {
	data, err := c.do(ctx, http.MethodGet, "/proxies", nil)
	if err != nil {
		return []ProxyGroupDetail{}, []int{}, err
	}
	var prxObj struct {
		Proxies map[string]map[string]any `json:"proxies"`
	}
	if err := json.Unmarshal(data, &prxObj); err != nil || prxObj.Proxies == nil {
		return []ProxyGroupDetail{}, []int{}, fmt.Errorf("无法解析 FlClash 返回的数据")
	}

	groups := []ProxyGroupDetail{}
	probeIndices := []int{}
	for name, info := range prxObj.Proxies {
		if idx, ok := ProbeIndexFromGroupName(name); ok {
			probeIndices = append(probeIndices, idx)
			continue
		}
		if proxyIgnoredNames[name] || IsInternalGroup(name) {
			continue
		}
		t, _ := info["type"].(string)
		tl := strings.ToLower(t)
		if proxyIgnoredTypes[tl] {
			continue
		}
		rawAll := jsonStringSlice(info["all"])
		if proxyGroupTypes[tl] || len(rawAll) > 0 {
			cleaned := make([]string, 0, len(rawAll))
			for _, item := range rawAll {
				if !IsInternalGroup(item) {
					cleaned = append(cleaned, item)
				}
			}
			var nowPtr *string
			if now, ok := info["now"].(string); ok && now != "" {
				nowPtr = strPtr(now)
			}
			groups = append(groups, ProxyGroupDetail{
				Name: name,
				Type: tl,
				Now:  nowPtr,
				All:  cleaned,
			})
		}
	}
	sort.Slice(groups, func(i, j int) bool { return strings.ToLower(groups[i].Name) < strings.ToLower(groups[j].Name) })
	sort.Ints(probeIndices)
	return groups, probeIndices, nil
}

func (c *ClashControllerClient) FetchSlotSelections(ctx context.Context) (map[string]string, error) {
	data, err := c.do(ctx, http.MethodGet, "/proxies", nil)
	if err != nil {
		return nil, err
	}
	var prxObj struct {
		Proxies map[string]map[string]any `json:"proxies"`
	}
	if err := json.Unmarshal(data, &prxObj); err != nil || prxObj.Proxies == nil {
		return nil, fmt.Errorf("无法解析 FlClash 返回的数据")
	}
	res := map[string]string{}
	for name, info := range prxObj.Proxies {
		if IsInternalSlotGroup(name) {
			if now, ok := info["now"].(string); ok {
				res[name] = now
			}
		}
	}
	return res, nil
}

func (c *ClashControllerClient) SelectProxy(ctx context.Context, group, node string) error {
	encoded := url.PathEscape(group)
	_, err := c.do(ctx, http.MethodPut, "/proxies/"+encoded, map[string]string{"name": node})
	return err
}

func (c *ClashControllerClient) FetchRuleProviders(ctx context.Context) ([]RuleProviderInfo, error) {
	data, err := c.do(ctx, http.MethodGet, "/providers/rules", nil)
	if err != nil {
		return []RuleProviderInfo{}, err
	}
	var obj struct {
		Providers map[string]map[string]any `json:"providers"`
	}
	if err := json.Unmarshal(data, &obj); err != nil || obj.Providers == nil {
		return []RuleProviderInfo{}, fmt.Errorf("无法解析 FlClash 返回的数据")
	}
	result := make([]RuleProviderInfo, 0, len(obj.Providers))
	for name, info := range obj.Providers {
		behavior, _ := info["behavior"].(string)
		ruleCount := jsonInt(info["ruleCount"])
		var updatedAt *string
		if u, ok := info["updatedAt"].(string); ok && u != "" {
			updatedAt = strPtr(u)
		}
		result = append(result, RuleProviderInfo{
			Name:      name,
			Behavior:  behavior,
			RuleCount: ruleCount,
			UpdatedAt: updatedAt,
		})
	}
	sort.Slice(result, func(i, j int) bool { return result[i].Name < result[j].Name })
	return result, nil
}

func (c *ClashControllerClient) ReloadRuleProvider(ctx context.Context, id string) error {
	encoded := url.PathEscape(id)
	_, err := c.do(ctx, http.MethodPut, "/providers/rules/"+encoded, nil)
	return err
}

func (c *ClashControllerClient) CloseConnection(ctx context.Context, id string) error {
	encoded := url.PathEscape(id)
	_, err := c.do(ctx, http.MethodDelete, "/connections/"+encoded, nil)
	return err
}

func (c *ClashControllerClient) CloseAllConnections(ctx context.Context) error {
	_, err := c.do(ctx, http.MethodDelete, "/connections", nil)
	return err
}

func (c *ClashControllerClient) FetchConnections(ctx context.Context) ([]ClashConnection, error) {
	data, err := c.do(ctx, http.MethodGet, "/connections", nil)
	if err != nil {
		return []ClashConnection{}, err
	}
	var obj struct {
		Connections []map[string]any `json:"connections"`
	}
	if err := json.Unmarshal(data, &obj); err != nil {
		return []ClashConnection{}, fmt.Errorf("无法解析 FlClash 返回的数据")
	}
	result := make([]ClashConnection, 0, len(obj.Connections))
	for _, item := range obj.Connections {
		id, _ := item["id"].(string)
		if id == "" {
			id = uuid.NewString()
		}
		meta, _ := item["metadata"].(map[string]any)
		process, _ := meta["process"].(string)
		processPath, _ := meta["processPath"].(string)
		network, _ := meta["network"].(string)
		host, _ := meta["host"].(string)
		destIP, _ := meta["destinationIP"].(string)
		destPort := ""
		if p := meta["destinationPort"]; p != nil {
			switch v := p.(type) {
			case string:
				destPort = v
			case float64:
				destPort = strconv.Itoa(int(v))
			}
		}
		rule, _ := item["rule"].(string)
		rulePayload, _ := item["rulePayload"].(string)
		chains := jsonStringSlice(item["chains"])
		upload := jsonInt64(item["upload"])
		download := jsonInt64(item["download"])

		result = append(result, ClashConnection{
			ID:              id,
			Process:         process,
			ProcessPath:     processPath,
			Network:         strings.ToUpper(network),
			Host:            host,
			DestinationIP:   destIP,
			DestinationPort: destPort,
			Rule:            rule,
			RulePayload:     rulePayload,
			Chains:          chains,
			UploadBytes:     upload,
			DownloadBytes:   download,
		})
	}
	return result, nil
}
