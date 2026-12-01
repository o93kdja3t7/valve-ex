defmodule Valve.MixProject do
  use Mix.Project

  def project do
    [
      app: :valve,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {Valve.Supervisor, []}
    ]
  end

  defp deps do
    [
      {:plug, "~> 1.15", optional: true}
    ]
  end
end
