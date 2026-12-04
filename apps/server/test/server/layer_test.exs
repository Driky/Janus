defmodule Server.LayerTest do
  # Each test writes a small Mix project into its tmp dir and runs
  # `mix compile` on it in a separate OS process: the boundary compiler
  # checks a whole project, so a wrong-way call can only be shown failing
  # in a project of its own. The fixture copies the real `Server.Layer` and
  # the boundary settings of this project's mix.exs, so it exercises the
  # convention contexts actually use, not a copy of it.
  use ExUnit.Case, async: true

  # A core with two contexts shaped like Server: Alpha, and Beta, which uses
  # Alpha's public API from its Infrastructure layer.
  @convention ~S'''
  defmodule Server do
    use Boundary, deps: [], exports: [{Alpha, :all}, {Beta, :all}]
  end

  defmodule Server.Repo do
    use Boundary
    def all, do: []
  end

  defmodule Server.Alpha do
    use Boundary, deps: [Server.Repo], exports: [Domain.Thing]
    def plan(name), do: Server.Alpha.Application.Plan.run(Server.Alpha.Naming.normalize(name))
  end

  defmodule Server.Alpha.Naming do
    def normalize(name), do: String.trim(name)
  end

  defmodule Server.Alpha.Domain do
    use Server.Layer, layer: :domain, exports: [Thing]
  end

  defmodule Server.Alpha.Domain.Thing do
    defstruct [:name]
    def new(name), do: %__MODULE__{name: name}
  end

  defmodule Server.Alpha.Application do
    use Server.Layer, layer: :application, exports: [Plan]
  end

  defmodule Server.Alpha.Application.Plan do
    def run(name), do: Server.Alpha.Domain.Thing.new(name)
  end

  defmodule Server.Alpha.Infrastructure do
    use Server.Layer, layer: :infrastructure
  end

  defmodule Server.Alpha.Infrastructure.Store do
    def load(name) do
      Server.Repo.all()
      Server.Alpha.Application.Plan.run(name)
    end
  end

  defmodule Server.Beta do
    use Boundary, deps: [Server.Repo, Server.Alpha]
    def available?, do: true
  end

  defmodule Server.Beta.Domain do
    use Server.Layer, layer: :domain
  end

  defmodule Server.Beta.Application do
    use Server.Layer, layer: :application
  end

  defmodule Server.Beta.Infrastructure do
    use Server.Layer, layer: :infrastructure
  end

  defmodule Server.Beta.Infrastructure.AlphaGateway do
    def plan(name) do
      %Server.Alpha.Domain.Thing{} = Server.Alpha.plan(name)
    end
  end

  defmodule ServerWeb do
    use Boundary, deps: [Server]
    def show(name), do: Server.Alpha.plan(name)
  end

  defmodule Server.Application do
    use Boundary, top_level?: true, deps: [Server, ServerWeb]
    def start, do: ServerWeb.show("start")
  end
  '''

  # Each row adds one module making a wrong-way call to the convention above.
  @violations [
    %{
      label: "a Domain module calling its context's Infrastructure",
      source: ~S"""
      defmodule Server.Alpha.Domain.Lookup do
        def find(name), do: Server.Alpha.Infrastructure.Store.load(name)
      end
      """,
      forbidden: "Server.Alpha.Infrastructure.Store",
      reason: "references from Server.Alpha.Domain to Server.Alpha.Infrastructure are not allowed"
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

  @tag :tmp_dir
  test "the layer convention compiles", %{tmp_dir: tmp_dir} do
    write_fixture(tmp_dir, [@convention])

    {output, exit_status} = compile_fixture(tmp_dir)

    assert exit_status == 0, output
    refute output =~ "forbidden reference"
  end

  # A library outside Elixir's standard library reaches a strict layer only
  # when Server, the context and the layer all list it.
  @tag :tmp_dir
  test "a layer may use a library listed down from Server", %{tmp_dir: tmp_dir} do
    listed_library = ~S"""
    defmodule Server do
      use Boundary, deps: [Logger], exports: [Gamma]
    end

    defmodule Server.Gamma do
      use Boundary, deps: [Logger]
    end

    defmodule Server.Gamma.Domain do
      use Server.Layer, layer: :domain
    end

    defmodule Server.Gamma.Application do
      use Server.Layer, layer: :application, deps: [Logger]
    end

    defmodule Server.Gamma.Application.Audit do
      require Logger
      def run(name), do: Logger.info("planned #{name}")
    end

    defmodule Server.Gamma.Infrastructure do
      use Server.Layer, layer: :infrastructure
    end
    """

    write_fixture(tmp_dir, [listed_library])

    {output, exit_status} = compile_fixture(tmp_dir)

    assert exit_status == 0, output
    refute output =~ "forbidden reference"
  end

  for violation <- @violations do
    @tag :tmp_dir
    @tag violation: violation
    test "#{violation.label} fails compilation", %{tmp_dir: tmp_dir, violation: violation} do
      expected_error = "forbidden reference to #{violation.forbidden}\n  (#{violation.reason})"
      write_fixture(tmp_dir, [@convention, violation.source])

      {output, exit_status} = compile_fixture(tmp_dir)

      assert exit_status != 0, output
      assert output =~ expected_error
    end
  end

  defp write_fixture(dir, sources) do
    lib_dir = Path.join(dir, "lib")
    File.mkdir_p!(Path.join(lib_dir, "server"))
    File.write!(Path.join(dir, "mix.exs"), fixture_mix_exs())
    File.cp!(Mix.Project.config()[:lockfile], Path.join(dir, "mix.lock"))
    File.cp!("lib/server/layer.ex", Path.join(lib_dir, "server/layer.ex"))

    sources
    |> Enum.with_index()
    |> Enum.each(fn {source, index} ->
      File.write!(Path.join(lib_dir, "fixture_#{index}.ex"), source)
    end)
  end

  # The boundary settings come from this project's own config, so the
  # fixture fails exactly when `mix compile` would fail here.
  defp fixture_mix_exs do
    config = Mix.Project.config()
    compilers = inspect(config[:compilers])
    boundary = inspect(Keyword.get(config, :boundary, []))
    # The alias's function step only repairs builds made before boundary was
    # added; the fixture's build is always fresh, so only the tasks are kept.
    boundary_steps =
      config[:aliases][:"compile.boundary"] |> List.wrap() |> Enum.filter(&is_binary/1)

    boundary_alias = inspect("compile.boundary": boundary_steps)
    deps_path = inspect(Mix.Project.deps_path())

    """
    defmodule LayerFixture.MixProject do
      use Mix.Project

      def project do
        [
          app: :layer_fixture,
          version: "0.1.0",
          deps_path: #{deps_path},
          compilers: #{compilers},
          boundary: #{boundary},
          aliases: #{boundary_alias},
          deps: [{:boundary, "0.12.0", runtime: false}]
        ]
      end
    end
    """
  end

  defp compile_fixture(dir) do
    System.cmd("mix", ["compile"],
      cd: dir,
      stderr_to_stdout: true,
      env: [{"MIX_BUILD_PATH", nil}, {"MIX_DEPS_PATH", nil}]
    )
  end
end
