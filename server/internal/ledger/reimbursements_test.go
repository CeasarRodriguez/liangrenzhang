package ledger_test

import (
	"bytes"
	"encoding/base64"
	"errors"
	"image"
	"image/jpeg"
	"strings"
	"testing"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

const (
	submit   = "/api/ledger/reimbursements"
	requests = "/api/collections/reimbursements/records"
	entries  = "/api/collections/entries/records"
)

func application(t *testing.T, reviewer user) map[string]any {
	t.Helper()
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, image.NewGray(image.Rect(0, 0, 8, 8)), nil); err != nil {
		t.Fatal(err)
	}
	return map[string]any{
		"id": newID(), "reviewer": reviewer.id, "amount": 3820, "category": "餐饮", "occurred_on": "2026-09-21",
		"receipt": base64.StdEncoding.EncodeToString(buf.Bytes()), "message": "加班奶茶", "note": "偷偷准备礼物",
	}
}

func TestReimbursementApproval(t *testing.T) {
	h := newHarness(t, 3, time.Date(2026, 9, 22, 0, 0, 0, 0, time.UTC))
	alice, bob, eve, home, _ := h.couple()
	h.expect(h.do("POST", "/api/collections/goals/records", alice.token, map[string]any{
		"household": home, "start_month": "2026-09", "end_month": "2026-10",
		"planned_income": 20000, "savings_target": 11000,
	}), 200, "monthly allowance 4500")
	body := application(t, bob)
	id := body["id"].(string)
	path := submit + "/" + id + "/decision"
	body["status"], body["owner"], body["household"] = "approved", eve.id, "wrong"
	h.expect(h.do("POST", submit, "", body), 401, "no session")
	h.expect(h.do("POST", requests, alice.token, body), 403, "no direct create")
	for range 2 {
		r := h.expect(h.do("POST", submit, alice.token, body), 200, "submit and retry")
		if r.str("owner") != alice.id || r.str("household") != home || r.str("status") != "pending" || strings.Contains(r.raw, "偷偷") {
			t.Fatalf("unexpected request: %s", r.raw)
		}
	}
	if len(h.do("GET", entries, alice.token, nil).items()) != 0 || len(h.do("GET", "/api/collections/alerts/records", alice.token, nil).items()) != 0 {
		t.Fatal("pending expense counted")
	}
	r := h.expect(h.do("GET", requests+"/"+id, bob.token, nil), 200, "partner reads receipt")
	if r.str("receipt") != body["receipt"] || strings.Contains(r.raw, "偷偷") {
		t.Fatal("wrong receipt or exposed private note")
	}
	h.expect(h.do("GET", requests+"/"+id, eve.token, nil), 404, "other household")
	h.expect(h.do("GET", "/api/collections/reimbursement_notes/records/"+id, bob.token, nil), 403, "private draft")
	approve := map[string]any{"status": "approved", "amount": 1, "reply": "准了！"}
	h.expect(h.do("PATCH", requests+"/"+id, bob.token, approve), 403, "no direct patch")
	h.expect(h.do("POST", path, alice.token, approve), 403, "no self approval")
	h.expect(h.do("POST", path, eve.token, approve), 404, "no outsider approval")
	for range 2 {
		r = h.expect(h.do("POST", path, bob.token, approve), 200, "approve and retry")
		if r.str("status") != "approved" || r.str("receipt") != "" || strings.Contains(r.raw, "偷偷") {
			t.Fatal("decision leaked data")
		}
	}
	h.expect(h.do("POST", path, bob.token, map[string]any{"status": "declined"}), 400, "no reversal")
	r = h.expect(h.do("GET", requests+"/"+id, alice.token, nil), 200, "read back")
	if r.str("reply") != "准了！" || r.str("receipt") != "" || r.str("status") != "approved" {
		t.Fatal("wrong decision")
	}
	if len(h.do("GET", entries, alice.token, nil).items()) != 1 {
		t.Fatal("expected exactly one entry")
	}
	for _, member := range []user{alice, bob} {
		alerts := h.do("GET", "/api/collections/alerts/records", member.token, nil).items()
		if len(alerts) != 1 || alerts[0].(map[string]any)["kind"] != "month_80" {
			t.Fatalf("expected one budget reminder after approval, got %v", alerts)
		}
	}
	r = h.expect(h.do("GET", entries+"/"+id, bob.token, nil), 200, "read resulting expense")
	if r.str("owner") != alice.id || r.str("type") != "expense" || r.str("occurred_on") != "2026-09-21" ||
		r.str("category") != "餐饮" || r.body["amount"] != float64(3820) || r.str("title") != "" || strings.Contains(r.raw, "偷偷") {
		t.Fatalf("wrong bill: %s", r.raw)
	}
	notePath := "/api/collections/entry_details/records/" + id
	h.expect(h.do("GET", notePath, bob.token, nil), 404, "partner cannot see private note")
	if h.expect(h.do("GET", notePath, alice.token, nil), 200, "applicant's note").str("note") != body["note"] {
		t.Fatal("lost private note")
	}
	if n, err := h.app.CountRecords("reimbursement_notes"); err != nil || n != 0 {
		t.Fatal("leftover private draft")
	}
}

func TestReimbursementDeclineAndValidation(t *testing.T) {
	h := newHarness(t, 3, time.Now())
	alice, bob, eve, _, _ := h.couple()
	for key, bad := range map[string]any{"reviewer": alice.id, "occurred_on": "2026-02-30", "amount": -1, "category": " ", "receipt": "eA=="} {
		body := application(t, bob)
		body[key] = bad
		h.expect(h.do("POST", submit, alice.token, body), 400, key)
	}
	h.expect(h.do("POST", submit, alice.token, application(t, eve)), 400, "outside reviewer")
	body := application(t, alice)
	id := body["id"].(string)
	h.expect(h.do("POST", submit, bob.token, body), 200, "submit")
	path := submit + "/" + id + "/decision"
	h.expect(h.do("POST", path, alice.token, map[string]any{"status": "declined", "reply": "再核对下"}), 200, "decline")
	h.expect(h.do("POST", path, alice.token, map[string]any{"status": "approved"}), 400, "already declined")
	r := h.expect(h.do("GET", requests+"/"+id, bob.token, nil), 200, "read back")
	if r.str("receipt") != "" || r.str("status") != "declined" || len(h.do("GET", entries, bob.token, nil).items()) != 0 {
		t.Fatal("decline left bill or receipt")
	}
	if n, err := h.app.CountRecords("reimbursement_notes"); err != nil || n != 0 {
		t.Fatal("decline left private draft")
	}
}

func TestReimbursementWithdrawal(t *testing.T) {
	h := newHarness(t, 3, time.Now())
	alice, bob, _, _, _ := h.couple()
	body := application(t, bob)
	id := body["id"].(string)
	h.expect(h.do("POST", submit, alice.token, body), 200, "submit")
	path := submit + "/" + id + "/decision"
	withdraw := map[string]any{"status": "withdrawn"}
	h.expect(h.do("POST", path, bob.token, withdraw), 403, "only requester may withdraw")
	h.expect(h.do("POST", path, alice.token, withdraw), 200, "withdraw")
	h.expect(h.do("POST", path, bob.token, map[string]any{"status": "approved"}), 400, "stale approval")
	r := h.expect(h.do("GET", requests+"/"+id, bob.token, nil), 200, "read back")
	if r.str("receipt") != "" || r.str("status") != "withdrawn" || len(h.do("GET", entries, alice.token, nil).items()) != 0 {
		t.Fatal("withdrawal left bill or receipt")
	}
}

func TestReimbursementApprovalRollsBackTogether(t *testing.T) {
	h := newHarness(t, 3, time.Now())
	alice, bob, _, _, _ := h.couple()
	body := application(t, bob)
	id := body["id"].(string)
	h.expect(h.do("POST", submit, alice.token, body), 200, "submit")
	// Fail the final write, after creating the expense and moving the note.
	hook := h.app.OnRecordUpdate("reimbursements")
	key := hook.BindFunc(func(e *core.RecordEvent) error {
		return errors.New("simulated write failure")
	})
	path := submit + "/" + id + "/decision"
	approve := map[string]any{"status": "approved"}
	if h.do("POST", path, bob.token, approve).status == 200 {
		t.Fatal("unexpected success")
	}
	hook.Unbind(key)
	r := h.expect(h.do("GET", requests+"/"+id, alice.token, nil), 200, "read back")
	if r.str("status") != "pending" || r.str("receipt") != body["receipt"] || len(h.do("GET", entries, alice.token, nil).items()) != 0 {
		t.Fatal("incomplete rollback")
	}
	h.expect(h.do("POST", path, bob.token, approve), 200, "retry")
	if h.do("GET", "/api/collections/entry_details/records/"+id, alice.token, nil).str("note") != body["note"] {
		t.Fatal("retry lost the pending note")
	}
}
