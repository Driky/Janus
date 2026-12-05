defmodule Server.Identity.Domain.DomainError do
  @moduledoc """
  A business rule of the Identity context that an input or a command broke.
  Functions return its reason in `{:error, reason}`; the `!` variants, meant
  for trusted input, raise it, so a broken rule is never mistaken for a bug.
  """

  defexception [:reason, :message]

  @type reason :: {:invalid, String.t()} | {:invariant_violation, String.t()}

  @impl true
  def exception({_tag, message} = reason), do: %__MODULE__{reason: reason, message: message}
end
