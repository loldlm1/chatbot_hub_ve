defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicy do
  @moduledoc """
  Side-effect and approval policy for workflow tool grants.

  Phase 62 can execute read-only grants only. Higher-impact classes are
  represented safely but require approval and are blocked by runtime policy.
  """

  @side_effect_classes ~w(read_only write external_side_effect money admin destructive)
  @approval_required_classes ~w(write external_side_effect money admin destructive)

  def side_effect_classes, do: @side_effect_classes

  def valid_side_effect_class?(class) when class in @side_effect_classes, do: true
  def valid_side_effect_class?(_class), do: false

  def approval_required?("read_only"), do: false
  def approval_required?(class) when class in @approval_required_classes, do: true
  def approval_required?(_class), do: true

  def executable_in_phase62?("read_only"), do: true
  def executable_in_phase62?(class) when class in @approval_required_classes, do: false
  def executable_in_phase62?(_class), do: false

  def validate_class(class) when class in @side_effect_classes, do: :ok
  def validate_class(_class), do: {:error, :unknown_side_effect_class}

  def validate_grant_policy(side_effect_class, approval_required)
      when is_boolean(approval_required) do
    cond do
      not valid_side_effect_class?(side_effect_class) ->
        {:error, :unknown_side_effect_class}

      approval_required?(side_effect_class) and not approval_required ->
        {:error, :approval_required}

      true ->
        :ok
    end
  end

  def validate_grant_policy(_side_effect_class, _approval_required),
    do: {:error, :invalid_approval_requirement}

  def runtime_decision(side_effect_class, approval_required, opts \\ []) do
    approval_present? = Keyword.get(opts, :approval_present?, false)

    cond do
      not valid_side_effect_class?(side_effect_class) ->
        {:error, :unknown_side_effect_class}

      not executable_in_phase62?(side_effect_class) ->
        {:error, :side_effect_class_not_executable}

      approval_required and not approval_present? ->
        {:error, :tool_approval_missing}

      true ->
        :ok
    end
  end
end
