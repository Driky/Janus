defmodule Janus.Client.Decoder do
  @moduledoc """
  Turns a decoded JSON value into the type a generated operation declares for
  its response, using the type information oapi_generator writes into each
  schema module's `__fields__/1`.
  """

  @doc """
  Decodes `value`, as `JSON.decode/1` returns it, into `type`.
  """
  @spec decode(term(), term()) :: {:ok, term()}
  def decode(body, {module, type}) do
    fields =
      for {name, _field_type} <- module.__fields__(type) do
        {name, Map.get(body, Atom.to_string(name))}
      end

    {:ok, struct(module, fields)}
  end
end
