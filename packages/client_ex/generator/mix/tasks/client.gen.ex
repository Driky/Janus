defmodule Mix.Tasks.Client.Gen do
  @shortdoc "Generates the client from api/openapi.json, every component schema included"

  @moduledoc """
  Generates the client with `Janus.Client.Generator`, using a configuration
  profile of `config/config.exs`:

      $ mix client.gen default

  `mix generate`, an alias in `mix.exs`, empties the output folder first and
  formats the result after; use it rather than this task. It replaces
  oapi_generator's own `mix api.gen`, which only generates the schemas an
  operation reaches. Dev only, like oapi_generator.
  """

  use Mix.Task

  alias Janus.Client.Generator

  @requirements ["app.start"]

  @impl Mix.Task
  def run([profile]) do
    _state = Generator.run(profile)
    :ok
  end

  def run(_args), do: Mix.raise("Usage: mix client.gen PROFILE")
end
