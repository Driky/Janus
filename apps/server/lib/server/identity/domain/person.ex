defmodule Server.Identity.Domain.Person do
  @moduledoc """
  The Person aggregate: someone who takes part in events, independent of
  Discord. Their history belongs to their `PersonId`, never to a Discord ID,
  and they act through the identities linked to them.
  """

  alias Server.Identity.Domain.DiscordAccount
  alias Server.Identity.Domain.DisplayName
  alias Server.Identity.Domain.DomainError
  alias Server.Identity.Domain.PersonId

  @typedoc """
  An identity linked to a Person. A Discord account is the only kind yet;
  an email address and passkeys join this union later.
  """
  @type identity :: DiscordAccount.t()

  @enforce_keys [:id, :display_name, :identities]
  defstruct [:id, :display_name, :identities]

  @type t :: %__MODULE__{
          id: PersonId.t(),
          display_name: DisplayName.t(),
          identities: [identity()]
        }

  @doc """
  A Person with their ID, display name and linked identities. Refused
  without an identity, since nobody could act as them, and with the same
  identity twice, since an identity is linked to a Person once.
  """
  @spec new(PersonId.t(), DisplayName.t(), [identity()]) ::
          {:ok, t()} | {:error, DomainError.reason()}
  def new(%PersonId{}, %DisplayName{}, []),
    do: {:error, {:invariant_violation, "a Person has at least one identity"}}

  def new(%PersonId{} = id, %DisplayName{} = display_name, [_ | _] = identities) do
    if Enum.uniq(identities) == identities do
      {:ok, %__MODULE__{id: id, display_name: display_name, identities: identities}}
    else
      {:error, {:invariant_violation, "a Person has each identity linked once"}}
    end
  end
end
