defmodule Mix.Tasks.Client.Gen do
  @shortdoc "Generates the client from api/openapi.json, every component schema included"

  @moduledoc """
  Generates the client with `Janus.Client.Generator`, using a configuration
  profile of `config/config.exs`:

      $ mix client.gen default

  It replaces the output folder whole, and only once generation has
  succeeded, so a failed run leaves it as it was. `mix generate`, an alias
  in `mix.exs`, also formats the result after; use it rather than this
  task. It replaces oapi_generator's own `mix api.gen`, which only
  generates the schemas an operation reaches. It compiles in dev and test,
  like oapi_generator, and its `default` profile is set in dev only.
  """

  use Mix.Task

  alias Janus.Client.Generator

  @requirements ["app.start"]

  @impl Mix.Task
  def run([profile]) do
    Generator.run(profile)
  end

  def run(_args), do: Mix.raise("Usage: mix client.gen PROFILE")
end
