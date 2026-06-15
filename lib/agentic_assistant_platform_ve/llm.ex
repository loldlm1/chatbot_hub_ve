defmodule AgenticAssistantPlatformVe.LLM do
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Router

  def prepare(%Request{} = request, opts \\ []), do: Router.prepare(request, opts)
  def complete(%Request{} = request, opts \\ []), do: Router.complete(request, opts)
  def complete_prepared(route, opts \\ []), do: Router.complete_prepared(route, opts)
  def stream(%Request{} = request, opts \\ []), do: Router.stream(request, opts)
  def stream_prepared(route, opts \\ []), do: Router.stream_prepared(route, opts)
end
