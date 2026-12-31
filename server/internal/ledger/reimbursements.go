package ledger

import (
	"bytes"
	"database/sql"
	"encoding/base64"
	"errors"
	"image/jpeg"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/pocketbase/pocketbase/core"
)

var requestID = regexp.MustCompile(`^[a-z0-9]{15}$`)

func validReceipt(encoded string) bool {
	if len(encoded) == 0 || len(encoded) > 320*1024 {
		return false
	}
	data, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		return false
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 2048 || cfg.Height > 2048 {
		return false
	}
	_, err = jpeg.Decode(bytes.NewReader(data))
	return err == nil
}

func newRecord(tx core.App, collection, id string) (*core.Record, error) {
	c, err := tx.FindCollectionByNameOrId(collection)
	if err != nil {
		return nil, err
	}
	rec := core.NewRecord(c)
	rec.Id = id
	return rec, nil
}

func submitReimbursement(e *core.RequestEvent) error {
	var body struct {
		ID         string `json:"id"`
		Reviewer   string `json:"reviewer"`
		Amount     int64  `json:"amount"`
		Category   string `json:"category"`
		OccurredOn string `json:"occurred_on"`
		Receipt    string `json:"receipt"`
		Message    string `json:"message"`
		Note       string `json:"note"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("报销申请格式不正确", err)
	}
	body.Category = strings.TrimSpace(body.Category)
	body.Message = strings.TrimSpace(body.Message)
	body.Note = strings.TrimSpace(body.Note)
	home := e.Auth.GetString("household")
	if home == "" || body.Reviewer == "" || body.Reviewer == e.Auth.Id {
		return e.BadRequestError("请先邀请另一半加入家庭", nil)
	}
	_, dateErr := time.Parse(time.DateOnly, body.OccurredOn)
	if !requestID.MatchString(body.ID) || dateErr != nil || body.Amount < 1 || body.Amount > 100_000_000_000 ||
		body.Category == "" || len([]rune(body.Category)) > 20 || len([]rune(body.Message)) > 100 || len([]rune(body.Note)) > 200 {
		return e.BadRequestError("请核对金额、分类、日期和留言", nil)
	}
	if !validReceipt(body.Receipt) {
		return e.BadRequestError("请重新选择一张有效的消费截图", nil)
	}
	var request *core.Record
	err := e.App.RunInTransaction(func(tx core.App) error {
		reviewer, err := tx.FindRecordById("users", body.Reviewer)
		if err != nil || reviewer.GetString("household") != home {
			return e.BadRequestError("只能交给同一家庭的另一半审批", nil)
		}
		// A lost HTTP response must not turn a retry into a second bill.
		request, err = tx.FindRecordById("reimbursements", body.ID)
		if err == nil {
			if request.GetString("owner") != e.Auth.Id || request.GetString("household") != home ||
				request.GetString("reviewer") != body.Reviewer || request.GetInt64("amount") != body.Amount ||
				request.GetString("category") != body.Category || request.GetString("occurred_on") != body.OccurredOn ||
				request.GetString("message") != body.Message ||
				(request.GetString("status") == "pending" && request.GetString("receipt") != body.Receipt) {
				return e.BadRequestError("这笔申请已提交，请刷新报销记录", nil)
			}
			return nil
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		if _, err = tx.FindRecordById("entries", body.ID); err == nil {
			return e.BadRequestError("这笔消费已经入账", nil)
		} else if !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		request, err = newRecord(tx, "reimbursements", body.ID)
		if err != nil {
			return err
		}
		request.Set("household", home)
		request.Set("owner", e.Auth.Id)
		request.Set("reviewer", body.Reviewer)
		request.Set("amount", body.Amount)
		request.Set("category", body.Category)
		request.Set("occurred_on", body.OccurredOn)
		request.Set("receipt", body.Receipt)
		request.Set("message", body.Message)
		request.Set("status", "pending")
		if err := tx.Save(request); err != nil {
			return err
		}
		if body.Note != "" {
			note, err := newRecord(tx, "reimbursement_notes", request.Id)
			if err != nil {
				return err
			}
			note.Set("note", body.Note)
			return tx.Save(note)
		}
		return nil
	})
	if err != nil {
		return err
	}
	return e.JSON(http.StatusOK, request)
}

func decideReimbursement(e *core.RequestEvent) error {
	var body struct {
		Status string `json:"status"`
		Reply  string `json:"reply"`
	}
	if err := e.BindBody(&body); err != nil || (body.Status != "approved" && body.Status != "declined" && body.Status != "withdrawn") ||
		len([]rune(body.Reply)) > 100 {
		return e.BadRequestError("请确认审批结果和留言", nil)
	}

	id := e.Request.PathValue("id")
	var request *core.Record
	err := e.App.RunInTransaction(func(tx core.App) error {
		var err error
		request, err = tx.FindRecordById("reimbursements", id)
		if err != nil || request.GetString("household") != e.Auth.GetString("household") {
			return e.NotFoundError("找不到这笔申请", nil)
		}
		if body.Status == "withdrawn" {
			if request.GetString("owner") != e.Auth.Id || body.Reply != "" {
				return e.ForbiddenError("只能撤回自己的申请", nil)
			}
		} else if request.GetString("reviewer") != e.Auth.Id || request.GetString("owner") == e.Auth.Id {
			return e.ForbiddenError("只有另一半可以审批", nil)
		}
		if status := request.GetString("status"); status != "pending" {
			if status == body.Status {
				return nil
			}
			return e.BadRequestError("这笔申请已处理，请刷新报销记录", nil)
		}
		note, err := tx.FindRecordById("reimbursement_notes", id)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		if body.Status == "approved" {
			entry, err := newRecord(tx, "entries", id)
			if err != nil {
				return err
			}
			for _, key := range []string{"household", "owner", "amount", "category", "occurred_on"} {
				entry.Set(key, request.Get(key))
			}
			entry.Set("type", "expense")
			if err := tx.Save(entry); err != nil {
				return err
			}
			if note != nil {
				detail, err := newRecord(tx, "entry_details", id)
				if err != nil {
					return err
				}
				detail.Set("entry", id)
				detail.Set("owner", request.GetString("owner"))
				detail.Set("note", note.GetString("note"))
				if err := tx.Save(detail); err != nil {
					return err
				}
			}
		}
		if note != nil {
			if err := tx.Delete(note); err != nil {
				return err
			}
		}
		request.Set("status", body.Status)
		request.Set("reply", strings.TrimSpace(body.Reply))
		request.Set("receipt", "")
		return tx.Save(request)
	})
	if err != nil {
		return err
	}
	return e.JSON(http.StatusOK, request)
}
