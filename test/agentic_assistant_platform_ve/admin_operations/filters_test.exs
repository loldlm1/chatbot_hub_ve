defmodule AgenticAssistantPlatformVe.AdminOperations.FiltersTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AdminOperations.Filters

  test "native filters are bounded and reject removed workflow controls" do
    assert {:ok, f} =
             Filters.parse(%{
               "page_size" => "10",
               "sort" => "oldest",
               "outcome" => "failed",
               "id" => "chat_sess_abc123"
             })

    assert f.page_size == 10
    assert f.sort == "oldest"
    assert Filters.to_query_params(f)["id"] == "chat_sess_abc123"

    for attrs <- [
          %{"page_size" => "101"},
          %{"page" => "0"},
          %{"model" => "unsafe\nname"},
          %{"phase" => "planner"},
          %{"from" => "2020-01-01", "to" => "2026-01-01"}
        ] do
      assert {:error, _, errors} = Filters.parse(attrs)
      refute errors == %{}
    end
  end
end
