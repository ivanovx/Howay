defmodule Postbox.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      PostboxWeb.Telemetry,
      Postbox.Repo,
      {DNSCluster, query: Application.get_env(:postbox, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Postbox.PubSub},
      {Registry, keys: :unique, name: Postbox.Mail.Registry},
      {DynamicSupervisor, name: Postbox.Mail.MailboxSupervisor, strategy: :one_for_one},
      # Start a worker by calling: Postbox.Worker.start_link(arg)
      # {Postbox.Worker, arg},
      # Start to serve requests, typically the last entry
      PostboxWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Postbox.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    PostboxWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
