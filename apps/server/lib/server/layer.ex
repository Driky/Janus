defmodule Server.Layer do
  @moduledoc """
  Declares one layer of a bounded context as a boundary, so the dependency
  direction between layers is checked when the server compiles.

  A context `Server.<Context>` has three layers, each the root module of a
  sub-boundary:

      defmodule Server.Planning.Domain do
        use Server.Layer, layer: :domain
      end

      defmodule Server.Planning.Application do
        use Server.Layer, layer: :application, exports: [ConfirmDate]
      end

      defmodule Server.Planning.Infrastructure do
        use Server.Layer, layer: :infrastructure
      end

  The layer names its siblings from its own module name:

  - `:domain` lists no dependencies: not its context's, not a library's.
  - `:application` may use `Domain` only: no other context, no Repo, no
    library outside Elixir's standard library.
  - `:infrastructure` may use `Domain` and `Application`, plus whatever
    the context root lists in its own `deps`.

  `:exports` lists the layer's modules that the context root may use (and
  re-export as the context's public API), exactly as in `use Boundary`.
  `:deps` adds dependencies to the ones the layer gets.
  """

  # Contexts call this macro from every layer, including those that may use
  # nothing outside themselves, so anyone may use this module.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @layers [:domain, :application, :infrastructure]

  defmacro __using__(opts) do
    layer = Keyword.fetch!(opts, :layer)

    unless layer in @layers do
      raise ArgumentError, "unknown layer #{inspect(layer)}, expected one of #{inspect(@layers)}"
    end

    context = __CALLER__.module |> Module.split() |> Enum.drop(-1) |> module_name()
    deps = layer_deps(layer, context) ++ Keyword.get(opts, :deps, [])
    exports = Keyword.get(opts, :exports, [])

    quote do
      use Boundary,
        type: unquote(layer_type(layer)),
        deps: unquote(deps),
        exports: unquote(exports)
    end
  end

  # A relaxed sub-boundary also inherits the deps of its context and of
  # Server; a strict one gets only what it lists, and no library outside
  # Elixir's standard library.
  defp layer_type(:infrastructure), do: :relaxed
  defp layer_type(_layer), do: :strict

  defp layer_deps(:domain, _context), do: []
  defp layer_deps(:application, context), do: [module_name([context, Domain])]

  defp layer_deps(:infrastructure, context),
    do: [module_name([context, Domain]), module_name([context, Application])]

  # Runs only while a layer compiles, on module names written in the source,
  # so the atoms it creates are bounded by the code base, not by any input.
  # Module.safe_concat/1 would not do: a sibling layer's name may not be an
  # atom yet when this layer compiles first.
  # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
  defp module_name(parts), do: Module.concat(parts)
end
