defmodule AgenticAssistantPlatformVe.Providers.OAuthQuotaTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.Providers.OAuthQuota

  test "the selected transport truthfully reports its unavailable quota and reset capabilities" do
    status = OAuthQuota.status()
    assert status.state == :unavailable
    assert status.windows == []
    assert status.reset_credits == :unknown
    assert status.reset_supported == false
    assert {:error, :unavailable} = OAuthQuota.reset()
  end

  test "documented observations preserve variable and absent windows without inventing quota" do
    now = DateTime.utc_now()

    fixture = %{
      "rateLimits" => %{
        "primary" => %{
          "usedPercent" => 23,
          "windowDurationMins" => 180,
          "resetsAt" => 2_000_000_000
        },
        "secondary" => nil
      },
      "rateLimitResetCredits" => %{"availableCount" => 0, "credits" => []}
    }

    assert {:ok, status} = OAuthQuota.parse_observation(fixture, now)
    assert status.state == :supported
    assert status.observed_at == now
    assert [%{used_percent: 23, window_minutes: 180}] = status.windows
    assert status.reset_credits == %{available: false, count: 0}
    assert status.reset_supported == false

    assert {:ok, %{windows: [], reset_credits: :unknown}} =
             OAuthQuota.parse_observation(%{"rateLimits" => %{}}, now)

    assert {:error, :invalid_observation} =
             OAuthQuota.parse_observation(
               %{"rateLimits" => %{"primary" => %{"usedPercent" => "invalid"}}},
               now
             )
  end

  test "multiple buckets and reset-credit counts preserve observations without enabling runtime support" do
    window = %{"usedPercent" => 12.5, "windowDurationMins" => 15, "resetsAt" => 2_000_000_000}

    fixture = %{
      "rateLimitsByLimitId" => %{
        "codex" => %{
          "primary" => window,
          "secondary" => %{window | "windowDurationMins" => 10_080}
        },
        "codex_other" => %{"primary" => %{window | "windowDurationMins" => 60}}
      },
      "rateLimitResetCredits" => %{"availableCount" => 2, "credits" => []}
    }

    assert {:ok, result} = OAuthQuota.parse_observation(fixture, DateTime.utc_now())
    assert length(result.windows) == 3
    assert Enum.sort(Enum.map(result.windows, & &1.window_minutes)) == [15, 60, 10_080]
    assert result.reset_credits == %{available: true, count: 2}
    assert OAuthQuota.status().state == :unavailable
    assert OAuthQuota.status().reset_supported == false
  end
end
