package rpc

import (
	"testing"
)

func TestDecodeBlockResultsEvents(t *testing.T) {
	raw := []byte(`{
		"result": {
			"height": "2270500",
			"results": {
				"deliver_tx": [
					{
						"ResponseBase": {
							"Error": null,
							"Events": [
								{
									"type": "Trade",
									"pkg_path": "gno.land/r/ltzmaxwell/gnocast/markets",
									"attrs": [
										{"key": "action", "value": "BUY"},
										{"key": "market_id", "value": "mkt-000001"},
										{"key": "side", "value": "YES"},
										{"key": "collateral", "value": "50000000"}
									]
								},
								{
									"type": "Transfer",
									"pkg_path": "gno.land/r/gnoland/wugnot",
									"attrs": [{"key": "amount", "value": "100"}]
								}
							]
						}
					},
					{
						"ResponseBase": {
							"Error": {"@type": "/std.AbciError"},
							"Events": [
								{
									"type": "Trade",
									"pkg_path": "gno.land/r/ltzmaxwell/gnocast/markets",
									"attrs": [{"key": "market_id", "value": "should-skip"}]
								}
							]
						}
					}
				]
			}
		}
	}`)

	h, evs, err := DecodeBlockResultsEvents(raw, "gno.land/r/ltzmaxwell/gnocast/markets", "gno.land/r/ltzmaxwell/gnocast/oracle")
	if err != nil {
		t.Fatal(err)
	}
	if h != 2270500 {
		t.Fatalf("height=%d, want 2270500", h)
	}
	if len(evs) != 1 {
		t.Fatalf("expected 1 filtered event, got %d", len(evs))
	}
	if evs[0].Type != "Trade" || evs[0].Attrs["market_id"] != "mkt-000001" {
		t.Fatalf("unexpected event: %+v", evs[0])
	}
}
