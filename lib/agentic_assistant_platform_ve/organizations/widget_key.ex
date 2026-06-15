defmodule AgenticAssistantPlatformVe.Organizations.WidgetKey do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization

  @statuses ~w(active revoked)
  @allowed_scopes ~w(organization_widget:chat)

  schema "organization_widget_keys" do
    field :name, :string
    field :token_prefix, :string
    field :token_digest, :binary, redact: true
    field :scopes, {:array, :string}, default: []
    field :status, :string, default: "active"
    field :expires_at, :utc_datetime
    field :last_used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :rotated_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :replaced_by, __MODULE__

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def allowed_scopes, do: @allowed_scopes

  def create_changeset(widget_key, attrs) do
    widget_key
    |> cast(attrs, [:name, :scopes, :expires_at, :metadata])
    |> normalize_text(:name)
    |> normalize_scopes()
    |> validate_required([
      :organization_id,
      :assistant_id,
      :name,
      :token_prefix,
      :token_digest,
      :scopes,
      :status,
      :metadata
    ])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_length(:token_prefix, min: 12, max: 32)
    |> validate_format(:token_prefix, ~r/^aap_org_wgt_/)
    |> validate_inclusion(:status, @statuses)
    |> validate_scope_values()
    |> validate_map(:metadata)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> unique_constraint(:token_digest)
    |> check_constraint(:status, name: :organization_widget_keys_status_check)
    |> check_constraint(:token_prefix, name: :organization_widget_keys_token_prefix_check)
  end

  def lifecycle_changeset(widget_key, attrs) do
    widget_key
    |> cast(attrs, [:status, :last_used_at, :revoked_at, :rotated_at, :replaced_by_id])
    |> validate_inclusion(:status, @statuses)
    |> foreign_key_constraint(:replaced_by_id)
    |> check_constraint(:status, name: :organization_widget_keys_status_check)
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp normalize_scopes(changeset) do
    update_change(changeset, :scopes, fn
      scopes when is_list(scopes) ->
        scopes
        |> Enum.map(&to_string/1)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()
        |> Enum.sort()

      value ->
        value
    end)
  end

  defp validate_scope_values(changeset) do
    validate_change(changeset, :scopes, fn :scopes, scopes ->
      cond do
        not is_list(scopes) ->
          [scopes: "must be a list of scope strings"]

        scopes == [] ->
          [scopes: "must include at least one scope"]

        not Enum.all?(scopes, &is_binary/1) ->
          [scopes: "must contain only strings"]

        not MapSet.subset?(MapSet.new(scopes), MapSet.new(@allowed_scopes)) ->
          [scopes: "contains scopes that are not allowed for organization widget tokens"]

        true ->
          []
      end
    end)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
