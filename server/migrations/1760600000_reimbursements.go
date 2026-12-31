package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

func init() {
	m.Register(func(app core.App) error {
		homes, err := app.FindCollectionByNameOrId("households")
		if err != nil {
			return err
		}
		// Only the ledger routes can submit or decide. There is no public
		// file URL for the receipt, and it is cleared on either decision.
		c := core.NewBaseCollection("reimbursements")
		c.ListRule = types.Pointer("@request.auth.id != '' && household = @request.auth.household && " +
			"(owner = @request.auth.id || reviewer = @request.auth.id)")
		c.ViewRule = c.ListRule
		c.Fields.Add(
			&core.RelationField{Name: "household", CollectionId: homes.Id, MaxSelect: 1, Required: true, CascadeDelete: true},
			&core.RelationField{Name: "owner", CollectionId: usersCollectionId, MaxSelect: 1, Required: true},
			&core.RelationField{Name: "reviewer", CollectionId: usersCollectionId, MaxSelect: 1, Required: true},
			&core.NumberField{Name: "amount", OnlyInt: true, Min: types.Pointer(1.0), Max: types.Pointer(100_000_000_000.0), Required: true},
			&core.TextField{Name: "category", Required: true, Max: 20},
			&core.TextField{Name: "occurred_on", Required: true, Pattern: datePattern},
			&core.TextField{Name: "receipt", Max: 320 * 1024},
			&core.TextField{Name: "message", Max: 100},
			&core.TextField{Name: "reply", Max: 100},
			&core.SelectField{Name: "status", Values: []string{"pending", "approved", "declined", "withdrawn"}, MaxSelect: 1, Required: true},
			&core.AutodateField{Name: "created", OnCreate: true},
			&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true},
		)
		c.AddIndex("idx_reimbursements_sync", false, "household, updated", "")
		if err := app.Save(c); err != nil {
			return err
		}

		// Pending private notes have no API access or relation from shared
		// records. Approval moves the note to entry_details under the same id.
		notes := core.NewBaseCollection("reimbursement_notes")
		notes.Fields.Add(&core.TextField{Name: "note", Max: 200, Required: true})
		return app.Save(notes)
	}, func(app core.App) error {
		for _, name := range []string{"reimbursement_notes", "reimbursements"} {
			c, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				return err
			}
			if err := app.Delete(c); err != nil {
				return err
			}
		}
		return nil
	})
}
