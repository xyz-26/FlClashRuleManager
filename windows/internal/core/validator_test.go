package core

import "testing"

func TestRuleValidator(t *testing.T) {
	validApp := AppRule{
		DisplayName: "Edge",
		MatchMode:   MatchProcessPathWildcard,
		Content:     `C:\Program Files\Edge\*`,
		Target:      "DIRECT",
		SubConditions: []AppSubCondition{
			{Kind: SubIPCIDR6, Value: "::/0", NoResolve: true},
			{Kind: SubDSTPort, Value: "80/443/8000-8100"},
		},
	}
	if errs := ValidateAppRule(validApp); len(errs) != 0 {
		t.Fatalf("expected valid app rule, got %v", errs)
	}

	if errs := ValidateAppRule(AppRule{MatchMode: MatchProcessNameRegex, Content: "[unclosed"}); len(errs) == 0 {
		t.Fatal("expected error for invalid regex")
	}
	if errs := ValidateAppRule(AppRule{MatchMode: MatchProcessName, Content: "foo,bar"}); len(errs) == 0 {
		t.Fatal("expected error for comma in non-regex match")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionAND, Content: "((NETWORK,UDP)"}); len(errs) == 0 {
		t.Fatal("expected error for unbalanced parens")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionAND, Content: "((NETWORK,UDP),(DST-PORT,443))"}); len(errs) != 0 {
		t.Fatal("expected valid compound AND rule")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionIPCIDR, Content: "010.0.0.1/8"}); len(errs) == 0 {
		t.Fatal("expected error for leading zero IPv4 octet")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionIPCIDR, Content: "10.0.0.1"}); len(errs) == 0 {
		t.Fatal("expected error for CIDR without prefix")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionIPCIDR6, Content: "foo:bar/64"}); len(errs) == 0 {
		t.Fatal("expected error for invalid IPv6 CIDR")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionIPASN, Content: "-1"}); len(errs) == 0 {
		t.Fatal("expected error for negative ASN")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionDomainSuffix, Content: "exa mple.com"}); len(errs) == 0 {
		t.Fatal("expected error for whitespace in domain rule")
	}
	if errs := ValidateGeneralRule(GeneralRule{Action: ActionDSTPort, Content: "9000-8000"}); len(errs) == 0 {
		t.Fatal("expected error for reversed port range")
	}
}
