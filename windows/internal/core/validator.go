package core

import (
	"fmt"
	"net/netip"
	"regexp"
	"strconv"
	"strings"
	"unicode"
)

func ValidateAppRule(rule AppRule) []string {
	var errs []string
	content := strings.TrimSpace(rule.Content)
	if content == "" {
		return []string{"匹配值不能为空"}
	}
	if containsControlChars(content) {
		errs = append(errs, "匹配值不能包含换行或控制字符")
	}

	switch rule.MatchMode {
	case MatchProcessNameRegex, MatchProcessPathRegex:
		if _, err := regexp.Compile(content); err != nil {
			errs = append(errs, "正则表达式语法无效："+content)
		}
	case MatchProcessName, MatchProcessPath, MatchProcessNameWildcard, MatchProcessPathWildcard:
		if strings.Contains(content, ",") {
			errs = append(errs, "非正则匹配值不能包含逗号 `,`")
		}
	}

	hasNonEmptySub := false
	for _, c := range rule.SubConditions {
		if strings.TrimSpace(c.Value) != "" {
			hasNonEmptySub = true
			break
		}
	}
	if hasNonEmptySub && !hasBalancedParentheses(content) {
		errs = append(errs, "存在细分条件时，主匹配值中的括号必须成对匹配")
	}

	for i, cond := range rule.SubConditions {
		value := strings.TrimSpace(cond.Value)
		if value == "" {
			continue
		}
		label := fmt.Sprintf("子条件 #%d（%s）", i+1, cond.Kind)
		if containsControlChars(value) {
			errs = append(errs, label+"不能包含换行或控制字符")
			continue
		}
		if strings.Contains(value, ",") {
			errs = append(errs, label+"不能包含逗号 `,`")
			continue
		}
		if !hasBalancedParentheses(value) {
			errs = append(errs, label+"中的括号必须成对匹配")
			continue
		}
		switch cond.Kind {
		case SubIPCIDR:
			if !isValidCIDR(value, 32, false) {
				errs = append(errs, label+"不是有效的 IPv4 CIDR（例如 100.64.0.0/10）")
			}
		case SubIPCIDR6:
			if !isValidCIDR(value, 128, true) {
				errs = append(errs, label+"不是有效的 IPv6 CIDR（例如 ::/0）")
			}
		case SubDSTPort:
			if !isValidPortOrRange(value) {
				errs = append(errs, label+"端口范围无效（支持 1-65535、8000-8100 或 80/443/8000-8100）")
			}
		case SubNetwork:
			upper := strings.ToUpper(value)
			if upper != "TCP" && upper != "UDP" {
				errs = append(errs, label+"只支持 TCP 或 UDP")
			}
		case SubDomain, SubDomainSuffix, SubDomainKeyword:
			if containsWhitespace(value) {
				errs = append(errs, label+"不能包含空格")
			}
		}
	}

	return errs
}

func ValidateGeneralRule(rule GeneralRule) []string {
	var errs []string
	content := strings.TrimSpace(rule.Content)
	if content == "" {
		return []string{"匹配内容不能为空"}
	}
	if containsControlChars(content) {
		errs = append(errs, "匹配内容不能包含换行或控制字符")
	}

	switch rule.Action {
	case ActionAND, ActionOR, ActionNOT:
		if !hasBalancedParentheses(content) {
			errs = append(errs, "复合规则括号未配对")
		}
		if !strings.HasPrefix(content, "(") || !strings.HasSuffix(content, ")") {
			errs = append(errs, "复合规则须以 `(` 开头并以 `)` 结尾，例如 ((NETWORK,UDP),(DST-PORT,443))")
		}
	case ActionDomainRegex:
		if _, err := regexp.Compile(content); err != nil {
			errs = append(errs, "域名正则表达式无效："+content)
		}
	case ActionIPCIDR, ActionSrcIPCIDR:
		if strings.Contains(content, ",") || !isValidCIDR(content, 32, false) {
			errs = append(errs, "IPv4 CIDR 格式无效（例如 100.64.0.0/10）")
		}
	case ActionIPCIDR6:
		if strings.Contains(content, ",") || !isValidCIDR(content, 128, true) {
			errs = append(errs, "IPv6 CIDR 格式无效（例如 ::/0 或 2409::/16）")
		}
	case ActionIPASN:
		asn, err := strconv.Atoi(content)
		if strings.Contains(content, ",") || err != nil || asn <= 0 {
			errs = append(errs, "ASN 必须为正整数（例如 13335）")
		}
	case ActionDSTPort, ActionSrcPort:
		if strings.Contains(content, ",") || !isValidPortOrRange(content) {
			errs = append(errs, "端口格式无效（支持 1-65535、8000-8100 或 80/443/8000-8100）")
		}
	case ActionNetwork:
		upper := strings.ToUpper(content)
		if upper != "TCP" && upper != "UDP" {
			errs = append(errs, "传输协议只支持 TCP 或 UDP")
		}
	case ActionDomain, ActionDomainSuffix, ActionDomainKeyword, ActionDomainWildcard, ActionGeosite, ActionGeoIP:
		if strings.Contains(content, ",") {
			errs = append(errs, "匹配内容不能包含逗号 `,`")
		}
		if containsWhitespace(content) {
			errs = append(errs, "匹配内容不能包含空格")
		}
	}

	return errs
}

func containsControlChars(s string) bool {
	for _, r := range s {
		if unicode.IsControl(r) {
			return true
		}
	}
	return false
}

func containsWhitespace(s string) bool {
	for _, r := range s {
		if unicode.IsSpace(r) {
			return true
		}
	}
	return false
}

func hasBalancedParentheses(s string) bool {
	depth := 0
	for _, r := range s {
		if r == '(' {
			depth++
		} else if r == ')' {
			depth--
			if depth < 0 {
				return false
			}
		}
	}
	return depth == 0
}

func isValidCIDR(value string, maxPrefix int, requireColon bool) bool {
	parts := strings.Split(value, "/")
	if len(parts) != 2 {
		return false
	}
	ipStr, prefixStr := parts[0], parts[1]
	if ipStr == "" || prefixStr == "" {
		return false
	}
	for _, r := range prefixStr {
		if r < '0' || r > '9' {
			return false
		}
	}
	prefix, err := strconv.Atoi(prefixStr)
	if err != nil || prefix < 0 || prefix > maxPrefix {
		return false
	}
	addr, err := netip.ParseAddr(ipStr)
	if err != nil {
		return false
	}
	if requireColon {
		return addr.Is6() && !addr.Is4In6() || (addr.Is6() && strings.Contains(ipStr, ":"))
	}
	if !addr.Is4() {
		return false
	}
	octets := strings.Split(ipStr, ".")
	if len(octets) != 4 {
		return false
	}
	for _, o := range octets {
		if len(o) > 1 && strings.HasPrefix(o, "0") {
			return false
		}
	}
	return true
}

func isValidPortOrRange(value string) bool {
	segments := strings.Split(value, "/")
	if len(segments) == 0 {
		return false
	}
	for _, seg := range segments {
		if seg == "" {
			return false
		}
		if strings.Contains(seg, "-") {
			parts := strings.Split(seg, "-")
			if len(parts) != 2 {
				return false
			}
			a, errA := strconv.Atoi(parts[0])
			b, errB := strconv.Atoi(parts[1])
			if errA != nil || errB != nil || a < 1 || a > 65535 || b < 1 || b > 65535 || a > b {
				return false
			}
		} else {
			p, err := strconv.Atoi(seg)
			if err != nil || p < 1 || p > 65535 {
				return false
			}
		}
	}
	return true
}
