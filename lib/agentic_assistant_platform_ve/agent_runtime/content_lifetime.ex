defmodule AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime do
  @moduledoc "Copies inherit the earliest source expiry; resumption never renews raw content."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  def bind(lease, expiries) when is_list(expiries) do
    Admission.with_lease(lease, fn run, now -> bind!(run, expiries, now) end)
  end

  @doc false
  def bind!(run, expiries, now) do
    root = Repo.get!(Run, run.root_id, log: false)

    expiry =
      Enum.reduce(
        [run.content_expires_at, root.content_expires_at | expiries],
        DateTime.add(now, 30, :day),
        &earliest/2
      )

    if DateTime.compare(expiry, now) != :gt, do: Repo.rollback(:content_expired)

    Repo.update_all(
      from(r in Run, where: r.root_id == ^root.id and r.content_expires_at > ^expiry),
      set: [content_expires_at: expiry]
    )

    %{run | content_expires_at: expiry}
  end

  def earliest(%DateTime{} = value, %DateTime{} = acc) do
    selected = if DateTime.compare(value, acc) == :lt, do: value, else: acc
    DateTime.from_unix!(DateTime.to_unix(selected, :microsecond), :microsecond)
  end

  def earliest(_, acc), do: acc

  def current!(run, now) do
    if is_nil(run.content_expires_at) or DateTime.compare(run.content_expires_at, now) != :gt,
      do: Repo.rollback(:content_expired)

    :ok
  end
end
