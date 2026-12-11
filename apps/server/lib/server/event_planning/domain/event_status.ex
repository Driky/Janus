defmodule Server.EventPlanning.Domain.EventStatus do
  @moduledoc """
  Where an event is in its lifecycle (see "Event lifecycle" in
  `docs/design.md`):

    * `:draft`: private to its organizers until it is published;
    * `:gauging_interest`: a call for interest, with a tentative date or none;
    * `:picking_a_date`: a date poll is open;
    * `:scheduled`: the date is fixed;
    * `:took_place`: its end has passed, the scheduler marked it, and remaining
      expenses are recorded;
    * `:settling_up`: transfers are proposed, sent and confirmed;
    * `:done`: its post is closed and locked;
    * `:cancelled`: an organizer cancelled it, before it took place.

  An event starts as a draft; publishing makes it scheduled or gauging
  interest, cancelling cancelled, and the scheduler marks a scheduled one
  took place once its end has passed. The other statuses come with the
  stories that reach them.
  """

  @type t ::
          :draft
          | :gauging_interest
          | :picking_a_date
          | :scheduled
          | :took_place
          | :settling_up
          | :done
          | :cancelled

  @all [
    :draft,
    :gauging_interest,
    :picking_a_date,
    :scheduled,
    :took_place,
    :settling_up,
    :done,
    :cancelled
  ]

  @taking_interest [:gauging_interest, :picking_a_date, :scheduled]
  @taking_going [:scheduled]

  @doc """
  The statuses in which an event takes a declaration of interest: published,
  and before Took place, and not cancelled.
  """
  @spec taking_interest() :: [:gauging_interest | :picking_a_date | :scheduled, ...]
  def taking_interest, do: @taking_interest

  @doc """
  The statuses in which an event takes a confirmation of Going: scheduled,
  its date fixed for good.
  """
  @spec taking_going() :: [:scheduled, ...]
  def taking_going, do: @taking_going

  @doc "Every status, in the lifecycle's order, Cancelled last."
  @spec all() :: [t(), ...]
  def all, do: @all
end
