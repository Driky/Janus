defmodule Janus.Client.DatePollLeader do
  @moduledoc """
  Provides the type of a DatePollLeader: one of its variants, told apart by their `kind`
  """

  @type t ::
          Janus.Client.DatePollClearLeader.t()
          | Janus.Client.DatePollNoLeader.t()
          | Janus.Client.DatePollTie.t()

  @doc false
  @spec __discriminator__() :: String.t()
  def __discriminator__, do: "kind"

  @doc false
  @spec __variants__() :: %{String.t() => module()}
  def __variants__,
    do: %{
      "clear_leader" => Janus.Client.DatePollClearLeader,
      "none" => Janus.Client.DatePollNoLeader,
      "tie" => Janus.Client.DatePollTie
    }
end
