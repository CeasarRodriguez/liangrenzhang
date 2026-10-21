package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
)

// v1.4: fixed monthly expenses on goals, set aside before the monthly limit.
func init() {
	m.Register(func(app core.App) error {
		goals, err := app.FindCollectionByNameOrId("goals")
		if err != nil {
			return err
		}
		// [{"name", "amount" (cents), "category"?, "from"?, "to"?}]
		goals.Fields.Add(&core.JSONField{Name: "fixed_expenses", MaxSize: 8192})
		return app.Save(goals)
	}, func(app core.App) error {
		goals, err := app.FindCollectionByNameOrId("goals")
		if err != nil {
			return nil
		}
		goals.Fields.RemoveByName("fixed_expenses")
		return app.Save(goals)
	})
}
