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
  alias Server.Identity.Domain.TimeZone

  @typedoc """
  An identity linked to a Person. A Discord account is the only kind yet;
  an email address and passkeys join this union later.
  """
  @type identity :: DiscordAccount.t()

  @enforce_keys [:id, :display_name, :identities]
  defstruct [:id, :display_name, :identities, time_zone: nil]

  @typedoc """
  A Person's `time_zone` is a preference: the IANA zone they live in, which
  prefills what asks for a zone, nil until they give one.
  """
  @type t :: %__MODULE__{
          id: PersonId.t(),
          display_name: DisplayName.t(),
          identities: [identity()],
          time_zone: TimeZone.t() | nil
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

  @doc """
  The Discord account linked to the Person, picked by its kind among
  their identities (email and passkeys will join it), or nil for a Person
  with none, such as a web-only Person. A Person has one at most so far.
  """
  @spec discord_account(t()) :: DiscordAccount.t() | nil
  def discord_account(%__MODULE__{identities: identities}),
    do: Enum.find(identities, &match?(%DiscordAccount{}, &1))

  @doc "The Person, remembering `time_zone` as the zone they live in."
  @spec remember_time_zone(t(), TimeZone.t()) :: t()
  def remember_time_zone(%__MODULE__{} = person, %TimeZone{} = time_zone),
    do: %{person | time_zone: time_zone}
end
