defmodule Server.EventPlanning.Domain.DomainError do
  @moduledoc """
  A business rule of the Event Planning context that an input or a command
  broke. Functions return its reason in `{:error, reason}`; the `!`
  variants, meant for trusted input, raise it, so a broken rule is never
  mistaken for a bug.
  """

  defexception [:reason, :message]

  @type reason :: {:invalid, String.t()}

  @impl true
  def exception({_tag, message} = reason), do: %__MODULE__{reason: reason, message: message}

  @doc "The value of `{:ok, value}`; raises the reason of `{:error, reason}`."
  @spec unwrap!({:ok, value} | {:error, reason()}) :: value when value: term()
  def unwrap!({:ok, value}), do: value
  def unwrap!({:error, reason}), do: raise(__MODULE__, reason)
end
