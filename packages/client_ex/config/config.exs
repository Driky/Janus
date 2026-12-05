import Config

# Settings for `mix api.gen default`, which `mix generate` runs. oapi_generator
# is a dev-only dependency, so it is configured in dev only. A dependency's
# config is not loaded by the project that depends on it, so none of this
# reaches the bot.
if config_env() == :dev do
  config :oapi_generator,
    default: [
      reader: [
        file: "../../api/openapi.json"
      ],
      # The default renderer, which also writes each schema's __required__/1
      # (see generator/renderer.ex).
      renderer: Janus.Client.Generator.Renderer,
      output: [
        base_module: Janus.Client,
        # Everything under it is generated; `mix generate` empties it first.
        location: "lib/generated",
        # Every operation returns {:error, Janus.Client.Error.t()} on failure,
        # the error the hand-written transport (Janus.Client.Client) builds,
        # instead of the bare :error the generator writes for an operation
        # whose spec lists no error response.
        types: [error: {Janus.Client.Error, :t}]
      ]
    ]
end
