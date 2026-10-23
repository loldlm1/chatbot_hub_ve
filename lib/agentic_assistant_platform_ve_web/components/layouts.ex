defmodule AgenticAssistantPlatformVeWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use AgenticAssistantPlatformVeWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :current_operator, :any, default: nil
  attr :section, :atom, default: nil
  attr :current_path, :string, default: nil
  attr :tenant_workspace, :map, default: nil

  slot :inner_block, required: true

  def app(assigns) do
    assigns =
      assigns
      |> assign(:admin_navigation, admin_navigation())
      |> assign(:breadcrumbs, admin_breadcrumbs(assigns.current_path))

    ~H"""
    <a :if={@section == :admin} href="#admin-main" class="admin-skip-link">
      Skip to operations content
    </a>

    <div :if={@section == :admin} class="admin-shell">
      <header class="admin-topbar">
        <div class="admin-topbar__inner">
          <.link
            navigate={~p"/admin"}
            class="admin-brand"
            aria-label="Agentic Assistant Platform VE operations home"
          >
            <span class="admin-brand__mark" aria-hidden="true">
              <img src={~p"/images/logo.svg"} width="28" height="28" alt="" />
            </span>
            <span class="min-w-0">
              <span class="admin-brand__name">Agentic Assistant Platform VE</span>
              <span class="admin-brand__context">Operations console</span>
            </span>
          </.link>

          <div class="admin-topbar__controls">
            <div :if={@current_operator} class="admin-owner hidden md:block">
              <span class="admin-owner__label">Signed in as owner</span>
              <span class="admin-owner__email">{@current_operator.email}</span>
            </div>
            <.theme_toggle />
            <.form
              :if={@current_operator}
              for={%{}}
              action={~p"/admin/logout"}
              method="delete"
              class="hidden lg:block"
            >
              <button type="submit" class="btn btn-outline btn-sm">Sign out</button>
            </.form>

            <details class="admin-mobile-menu lg:hidden">
              <summary class="admin-mobile-menu__trigger">
                <.icon name="hero-bars-3" class="size-5" />
                <span>Menu</span>
              </summary>
              <div class="admin-mobile-menu__panel">
                <nav aria-label="Admin primary" data-admin-nav="mobile">
                  <ul class="admin-nav-list">
                    <li :for={item <- @admin_navigation}>
                      <.link
                        navigate={item.href}
                        class={admin_nav_class(@current_path, item)}
                        aria-current={admin_aria_current(@current_path, item)}
                      >
                        <.icon name={item.icon} class="size-5 shrink-0" />
                        <span>{item.label}</span>
                      </.link>
                    </li>
                  </ul>
                </nav>
                <div :if={@current_operator} class="admin-mobile-menu__session">
                  <div class="min-w-0">
                    <span class="admin-owner__label">Owner session</span>
                    <span class="admin-owner__email">{@current_operator.email}</span>
                  </div>
                  <.form for={%{}} action={~p"/admin/logout"} method="delete">
                    <button type="submit" class="btn btn-outline btn-sm">Sign out</button>
                  </.form>
                </div>
              </div>
            </details>
          </div>
        </div>
      </header>

      <div class="admin-shell__grid">
        <aside class="admin-sidebar" aria-label="Admin workspace">
          <div>
            <p class="admin-nav-label">Workspace</p>
            <nav aria-label="Admin primary" data-admin-nav="desktop">
              <ul class="admin-nav-list">
                <li :for={item <- @admin_navigation}>
                  <.link
                    navigate={item.href}
                    class={admin_nav_class(@current_path, item)}
                    aria-current={admin_aria_current(@current_path, item)}
                  >
                    <.icon name={item.icon} class="size-5 shrink-0" />
                    <span>{item.label}</span>
                  </.link>
                </li>
              </ul>
            </nav>
          </div>

          <div class="admin-sidebar__note">
            <.icon name="hero-shield-check" class="size-4 shrink-0" />
            <p>Owner-only workspace. Browser views exclude credentials and raw provider payloads.</p>
          </div>
        </aside>

        <main id="admin-main" class="admin-main" tabindex="-1">
          <nav aria-label="Breadcrumb" class="admin-breadcrumbs">
            <ol>
              <li :for={{item, index} <- Enum.with_index(@breadcrumbs)}>
                <.link :if={item.href} navigate={item.href}>{item.label}</.link>
                <span :if={!item.href} aria-current="page">{item.label}</span>
                <.icon
                  :if={index < length(@breadcrumbs) - 1}
                  name="hero-chevron-right"
                  class="size-3.5"
                />
              </li>
            </ol>
          </nav>

          <AgenticAssistantPlatformVeWeb.AdminComponents.tenant_workspace_nav
            :if={@tenant_workspace}
            workspace={@tenant_workspace}
          />

          <div class="admin-content">
            {render_slot(@inner_block)}
          </div>
        </main>
      </div>
    </div>

    <header :if={@section == :admin_login} class="admin-login-header">
      <.link navigate={~p"/admin/login"} class="admin-brand">
        <span class="admin-brand__mark" aria-hidden="true">
          <img src={~p"/images/logo.svg"} width="28" height="28" alt="" />
        </span>
        <span class="admin-brand__name">Agentic Assistant Platform VE Operations</span>
      </.link>
      <.theme_toggle />
    </header>

    <header :if={@section not in [:admin, :admin_login]} class="navbar px-4 sm:px-6 lg:px-8">
      <div class="flex-1">
        <a href="/" class="flex-1 flex w-fit items-center gap-2">
          <img src={~p"/images/logo.svg"} width="36" height="36" alt="" />
          <span class="text-sm font-semibold">v{Application.spec(:phoenix, :vsn)}</span>
        </a>
      </div>
      <div class="flex-none">
        <ul class="flex flex-column px-1 space-x-4 items-center">
          <li>
            <a href="https://phoenixframework.org/" class="btn btn-ghost">Website</a>
          </li>
          <li>
            <a href="https://github.com/phoenixframework/phoenix" class="btn btn-ghost">GitHub</a>
          </li>
          <li>
            <.theme_toggle />
          </li>
          <li>
            <a href="https://hexdocs.pm/phoenix/overview.html" class="btn btn-primary">
              Get Started <span aria-hidden="true">&rarr;</span>
            </a>
          </li>
        </ul>
      </div>
    </header>

    <main :if={@section != :admin} class="px-4 py-12 sm:px-6 sm:py-20 lg:px-8">
      <div class="mx-auto max-w-2xl space-y-4">
        {render_slot(@inner_block)}
      </div>
    </main>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="admin-theme-toggle" role="group" aria-label="Color theme">
      <button
        type="button"
        class="admin-theme-toggle__button"
        aria-label="Use system color theme"
        aria-pressed="false"
        title="System theme"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4" />
      </button>

      <button
        type="button"
        class="admin-theme-toggle__button"
        aria-label="Use light color theme"
        aria-pressed="false"
        title="Light theme"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4" />
      </button>

      <button
        type="button"
        class="admin-theme-toggle__button"
        aria-label="Use dark color theme"
        aria-pressed="false"
        title="Dark theme"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4" />
      </button>
    </div>
    """
  end

  defp admin_navigation do
    [
      %{label: "Overview", href: "/admin", icon: "hero-rectangle-group", match: :exact},
      %{
        label: "Tenants",
        href: "/admin/tenants",
        icon: "hero-building-storefront",
        match: :prefix
      },
      %{
        label: "Organizations",
        href: "/admin/organizations",
        icon: "hero-building-office-2",
        match: :prefix
      },
      %{
        label: "Analytics",
        href: "/admin/analytics",
        icon: "hero-presentation-chart-line",
        match: :exact
      },
      %{label: "Economics", href: "/admin/economics", icon: "hero-chart-bar", match: :exact},
      %{
        label: "Provider connections",
        href: "/admin/runtime/models",
        icon: "hero-cpu-chip",
        match: :exact
      },
      %{
        label: "Agent executions",
        href: "/admin/agent-runs",
        icon: "hero-list-bullet",
        match: :prefix
      },
      %{label: "Jobs", href: "/admin/system/jobs", icon: "hero-queue-list", match: :exact}
    ]
  end

  defp admin_nav_class(current_path, item) do
    ["admin-nav-link", admin_path_current?(current_path, item) && "admin-nav-link--current"]
  end

  defp admin_aria_current(current_path, item) do
    if admin_path_current?(current_path, item), do: "page"
  end

  defp admin_path_current?(current_path, %{href: href, match: :exact}), do: current_path == href

  defp admin_path_current?(current_path, %{href: href, match: :prefix})
       when is_binary(current_path) do
    current_path == href or String.starts_with?(current_path, href <> "/")
  end

  defp admin_path_current?(_current_path, _item), do: false

  defp admin_breadcrumbs(nil), do: [%{label: "Operations", href: nil}]
  defp admin_breadcrumbs("/admin"), do: [%{label: "Overview", href: nil}]

  defp admin_breadcrumbs("/admin/tenants"),
    do: [%{label: "Overview", href: "/admin"}, %{label: "Tenants", href: nil}]

  defp admin_breadcrumbs("/admin/organizations"),
    do: [%{label: "Overview", href: "/admin"}, %{label: "Organizations", href: nil}]

  defp admin_breadcrumbs("/admin/organizations/" <> _organization_path) do
    [
      %{label: "Overview", href: "/admin"},
      %{label: "Organizations", href: "/admin/organizations"},
      %{label: "Organization workspace", href: nil}
    ]
  end

  defp admin_breadcrumbs("/admin/tenants/" <> tenant_path) do
    [
      %{label: "Overview", href: "/admin"},
      %{label: "Tenants", href: "/admin/tenants"},
      %{label: tenant_breadcrumb_label(tenant_path), href: nil}
    ]
  end

  defp admin_breadcrumbs(path) do
    label =
      admin_navigation()
      |> Enum.find(&(&1.href == path))
      |> case do
        nil -> "Operations"
        item -> item.label
      end

    [%{label: "Overview", href: "/admin"}, %{label: label, href: nil}]
  end

  defp tenant_breadcrumb_label(path) do
    cond do
      String.contains?(path, "/settings/api-keys") -> "API keys"
      String.contains?(path, "/settings") -> "Settings"
      String.contains?(path, "/integrations/connections") -> "Connections"
      String.contains?(path, "/integrations/sync-runs") -> "Sync runs"
      String.contains?(path, "/knowledge/catalog") -> "Catalog"
      String.contains?(path, "/knowledge/rag") -> "RAG operations"
      String.contains?(path, "/llm-operations") -> "LLM operations"
      String.contains?(path, "/conversations/") -> "Conversation audit"
      String.ends_with?(path, "/conversations") -> "Conversations"
      String.contains?(path, "/turns/") -> "Turn audit"
      String.contains?(path, "/attempts/") -> "Attempt audit"
      true -> "Tenant workspace"
    end
  end
end
