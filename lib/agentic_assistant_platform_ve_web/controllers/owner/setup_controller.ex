defmodule AgenticAssistantPlatformVeWeb.Owner.SetupController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVeWeb.OwnerResponse

  @fields %{
    metadata: ~w(name),
    profile:
      ~w(enabled store_domain customer_segments jobs_to_be_done language_guidance selection_dimensions disambiguation_policy niche_boundaries operator_notes),
    organizations: ~w(name kind),
    organization: ~w(organization_public_id),
    origins: ~w(origin),
    disable_origin: []
  }

  def show(conn, _params), do: render_setup(conn, conn.query_params)
  def metadata(conn, _), do: change(conn, :metadata, &OwnerConsole.update_store/3)
  def profile(conn, _), do: change(conn, :profile, &OwnerConsole.update_profile/3)

  def organizations(conn, _),
    do: change(conn, :organizations, &OwnerConsole.create_organization/3)

  def organization(conn, _), do: change(conn, :organization, &OwnerConsole.assign_organization/3)
  def origins(conn, _), do: change(conn, :origins, &OwnerConsole.add_origin/3)

  def disable_origin(conn, %{"origin_id" => id}) do
    change(conn, :disable_origin, fn owner, public_id, _ ->
      OwnerConsole.disable_origin(owner, public_id, id)
    end)
  end

  defp change(conn, section, fun) do
    attrs = Map.drop(conn.body_params, ["_csrf_token"])
    valid? = conn.query_params == %{} and Map.keys(attrs) -- @fields[section] == []

    result =
      if valid?,
        do: fun.(conn.assigns.owner_id, conn.assigns.store.public_id, attrs),
        else: {:error, :invalid_request}

    case result do
      {:ok, _} ->
        conn |> put_flash(:info, notice(section)) |> redirect(to: base(conn) <> "/setup")

      {:error, :validation} ->
        conn
        |> put_status(422)
        |> render_setup(%{}, %{
          section: Atom.to_string(section),
          values: safe_values(attrs, @fields[section])
        })

      {:error, reason} ->
        OwnerResponse.error(conn, reason)
    end
  end

  defp render_setup(conn, params, form \\ nil) do
    case OwnerConsole.setup(conn.assigns.owner_id, conn.assigns.store.public_id, params) do
      {:ok, data} ->
        assigns =
          Map.merge(data, %{
            page_title: "Setup",
            active_tab: :setup,
            form: form_dto(form),
            notice: conn.assigns.flash["info"],
            error: if(form, do: "Check the field limits and try again.")
          })

        render(conn, :setup, assigns)

      {:error, reason} ->
        OwnerResponse.error(conn, reason)
    end
  end

  defp form_dto(nil), do: %{}
  defp form_dto(form), do: %{"section" => form.section, "values" => form.values}

  defp safe_values(attrs, allowed),
    do: attrs |> Map.take(allowed) |> Enum.filter(fn {_k, v} -> is_binary(v) end) |> Map.new()

  defp base(conn), do: "/owner/stores/" <> conn.assigns.store.public_id
  defp notice(:metadata), do: "Store details saved."
  defp notice(:profile), do: "Store expertise saved."

  defp notice(:organizations),
    do: "Organization created. Assign it explicitly to group this store."

  defp notice(:organization), do: "Organization assigned."
  defp notice(:origins), do: "Origin added."
  defp notice(:disable_origin), do: "Origin disabled."
end
