defmodule Server.LayerViolationTest do
  # Each parameter adds one module making a wrong-way call to the layer
  # convention (Server.LayerFixture.convention/0). Parameterized, so the
  # rows compile their projects concurrently.
  use ExUnit.Case,
    async: true,
    parameterize: [
      %{
        label: "a Domain module calling its context's Infrastructure",
        source: ~S"""
        defmodule Server.Alpha.Domain.Lookup do
          def find(name), do: Server.Alpha.Infrastructure.Store.load(name)
        end
        """,
        forbidden: "Server.Alpha.Infrastructure.Store",
        reason:
          "references from Server.Alpha.Domain to Server.Alpha.Infrastructure are not allowed"
      },
      %{
        label: "a Domain module calling its context's Application",
        source: ~S"""
        defmodule Server.Alpha.Domain.Shortcut do
          def plan(name), do: Server.Alpha.Application.Plan.run(name)
        end
        """,
        forbidden: "Server.Alpha.Application.Plan",
        reason: "references from Server.Alpha.Domain to Server.Alpha.Application are not allowed"
      },
      %{
        label: "an Application module calling its context's Infrastructure",
        source: ~S"""
        defmodule Server.Alpha.Application.Reload do
          def run(name), do: Server.Alpha.Infrastructure.Store.load(name)
        end
        """,
        forbidden: "Server.Alpha.Infrastructure.Store",
        reason:
          "references from Server.Alpha.Application to Server.Alpha.Infrastructure are not allowed"
      },
      %{
        label: "a Domain module calling the Repo its context depends on",
        source: ~S"""
        defmodule Server.Alpha.Domain.Persisted do
          def all, do: Server.Repo.all()
        end
        """,
        forbidden: "Server.Repo",
        reason: "references from Server.Alpha.Domain to Server.Repo are not allowed"
      },
      %{
        label: "an Application module calling another context's public API",
        source: ~S"""
        defmodule Server.Beta.Application.PlanWithAlpha do
          def run(name), do: Server.Alpha.plan(name)
        end
        """,
        forbidden: "Server.Alpha",
        reason: "references from Server.Beta.Application to Server.Alpha are not allowed"
      },
      %{
        label: "an Application module calling the Repo its context depends on",
        source: ~S"""
        defmodule Server.Alpha.Application.Persist do
          def run, do: Server.Repo.all()
        end
        """,
        forbidden: "Server.Repo",
        reason: "references from Server.Alpha.Application to Server.Repo are not allowed"
      },
      %{
        label: "an Application module calling a library it does not list",
        source: ~S"""
        defmodule Server.Alpha.Application.Audit do
          require Logger
          def run(name), do: Logger.info("planned #{name}")
        end
        """,
        forbidden: "Logger",
        reason: "references from Server.Alpha.Application to Logger are not allowed"
      },
      %{
        label: "a context calling another context's layer instead of its public API",
        source: ~S"""
        defmodule Server.Beta.Infrastructure.PlanShortcut do
          def plan(name), do: Server.Alpha.Application.Plan.run(name)
        end
        """,
        forbidden: "Server.Alpha.Application.Plan",
        reason:
          "references from Server.Beta.Infrastructure to Server.Alpha.Application are not allowed"
      },
      %{
        label: "a context calling a module another context keeps private",
        source: ~S"""
        defmodule Server.Beta.Infrastructure.NamingShortcut do
          def normalize(name), do: Server.Alpha.Naming.normalize(name)
        end
        """,
        forbidden: "Server.Alpha.Naming",
        reason: "module Server.Alpha.Naming is not exported by its owner boundary Server.Alpha"
      },
      %{
        label: "a context calling a context it does not list as a dependency",
        source: ~S"""
        defmodule Server.Alpha.Infrastructure.BetaGateway do
          def beta_available?, do: Server.Beta.available?()
        end
        """,
        forbidden: "Server.Beta",
        reason: "references from Server.Alpha.Infrastructure to Server.Beta are not allowed"
      },
      %{
        label: "the web layer calling a context's layer instead of its public API",
        source: ~S"""
        defmodule ServerWeb.PlanShortcut do
          def show(name), do: Server.Alpha.Application.Plan.run(name)
        end
        """,
        forbidden: "Server.Alpha.Application.Plan",
        reason: "references from ServerWeb to Server.Alpha.Application are not allowed"
      },
      %{
        label: "the web layer calling the Repo",
        source: ~S"""
        defmodule ServerWeb.RepoShortcut do
          def index, do: Server.Repo.all()
        end
        """,
        forbidden: "Server.Repo",
        reason: "references from ServerWeb to Server.Repo are not allowed"
      },
      %{
        label: "a context calling the web layer",
        source: ~S"""
        defmodule Server.Alpha.Infrastructure.WebShortcut do
          def show(name), do: ServerWeb.show(name)
        end
        """,
        forbidden: "ServerWeb",
        reason: "references from Server.Alpha.Infrastructure to ServerWeb are not allowed"
      }
    ]

  alias Server.LayerFixture

  @tag :tmp_dir
  test "the wrong-way call fails compilation with boundary's error", %{tmp_dir: tmp_dir} = row do
    expected_error = "forbidden reference to #{row.forbidden}\n  (#{row.reason})"
    LayerFixture.write(tmp_dir, [LayerFixture.convention(), row.source])

    {output, exit_status} = LayerFixture.compile(tmp_dir)

    assert exit_status != 0, output
    assert output =~ expected_error
  end
end
