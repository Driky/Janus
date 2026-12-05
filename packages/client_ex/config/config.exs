import Config

# Settings for `mix client.gen default`, which `mix generate` runs in dev. The
# tests of generator/ pass a profile of their own, so this one is set in dev
# only. A dependency's config is not loaded by the project that depends on it,
# so none of this reaches the bot.
if config_env() == :dev do
  config :oapi_generator,
    default: [
      reader: [
        file: "../../api/openapi.json"
      ],
      # The default processor, which also files the synthetic operations that
      # reach unreferenced schemas under a module of their own (see
      # generator/processor.ex and generator/generator.ex).
      processor: Janus.Client.Generator.Processor,
      # The domain event stream is a text/event-stream that never ends: a
      # request/response function for it would wait for a body until its
      # timeout, then fail. The bot reads it with a hand-written SSE layer
      # that decodes each message with Janus.Client.DomainEvents.decode/1,
      # so the operation is left out; its schemas are generated all the same.
      ignore: ["streamDomainEvents"],
      # The default renderer, which also writes each schema's __required__/1
      # and never writes the synthetic operations (see generator/renderer.ex).
      renderer: Janus.Client.Generator.Renderer,
      output: [
        base_module: Janus.Client,
        # Everything under it is generated; `mix generate` replaces it whole.
        location: "lib/generated",
        # Every operation returns {:error, Janus.Client.Error.t()} on failure,
        # the error the hand-written transport (Janus.Client.Client) builds,
        # instead of the bare :error the generator writes for an operation
        # whose spec lists no error response.
        types: [error: {Janus.Client.Error, :t}]
      ]
    ]
end
