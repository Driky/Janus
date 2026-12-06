defmodule Server.EventPlanning do
  @moduledoc """
  The Event Planning bounded context, core: the events a group plans
  together, from a private draft to an archived post.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.EventPlanning.Domain`,
  `Server.EventPlanning.Application` and
  `Server.EventPlanning.Infrastructure` (see `Server.Layer`). Its tables
  live in the Postgres schema `event_planning`.
  """

  use Boundary, deps: [Server.Repo, Server.DomainEvents], exports: []
end
