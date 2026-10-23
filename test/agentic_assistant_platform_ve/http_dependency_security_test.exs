defmodule AgenticAssistantPlatformVe.HTTPDependencySecurityTest do
  use ExUnit.Case, async: true

  test "structured header strings reject CRLF and non-ASCII injection" do
    for value <- ["hello\r\nx-injected: yes", <<127>>, <<255>>] do
      assert_raise FunctionClauseError, fn ->
        :cow_http_struct_hd.item({:item, {:string, value}, []})
      end
    end

    assert IO.iodata_to_binary(:cow_http_struct_hd.item({:item, {:string, "a\"b"}, []})) ==
             "\"a\\\"b\""
  end
end
