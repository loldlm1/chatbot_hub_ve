defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Corpus do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  @unsafe_keys ~w(
    assistant_text
    customer_text
    full_transcript
    messages
    prompt
    provider_payload
    provider_request
    provider_response
    raw_prompt
    raw_transcript
    transcript
  )
  @max_turns 8
  @max_turn_characters 500
  @max_seed_dialogue_messages 40
  @max_seed_dialogue_characters 1_800
  @max_scenarios 40

  def default_dir,
    do: Path.join(:code.priv_dir(:agentic_assistant_platform_ve), "assistant_evaluation/corpora")

  # sobelow_skip ["Traversal.FileModule"]
  def load(id, opts \\ []) when is_binary(id) do
    corpus_dir = Keyword.get_lazy(opts, :corpus_dir, &default_dir/0)
    path = Path.join(corpus_dir, "#{id}.json")

    with {:ok, body} <- File.read(path),
         {:ok, decoded} <- Jason.decode(body),
         {:ok, corpus} <- from_map(decoded) do
      {:ok, Map.put(corpus, :path, path)}
    else
      {:error, %Jason.DecodeError{} = error} -> {:error, {:invalid_corpus_json, error.data}}
      {:error, :enoent} -> {:error, {:corpus_not_found, id}}
      {:error, reason} -> {:error, reason}
    end
  end

  def from_map(%{} = source) do
    with :ok <- reject_unsafe_keys(source),
         {:ok, id} <- required_string(source, "id"),
         {:ok, track} <- required_string(source, "track"),
         {:ok, scenarios} <- scenarios(source["scenarios"]),
         {:ok, default_behavior} <- behavior(source["default_behavior"] || %{}) do
      {:ok,
       %{
         id: id,
         version: integer(source["version"], 1),
         track: track,
         description: string(source["description"]),
         default_behavior: default_behavior,
         expected_tenant_setup: map(source["expected_tenant_setup"]),
         scenarios: scenarios
       }}
    end
  end

  def from_map(_source), do: {:error, :invalid_corpus}

  def to_cases(corpus, opts \\ []) when is_map(corpus) do
    models = Keyword.get(opts, :models, ["openrouter/openai/gpt-oss-120b"])
    prompt_budget_mode = Keyword.get(opts, :prompt_budget_mode, "8k")
    requested_workflow_contracts = requested_workflow_contracts(opts)

    for scenario <- corpus.scenarios,
        workflow_contract <- workflow_contracts(corpus, scenario, requested_workflow_contracts),
        model <- models do
      behavior = Map.merge(corpus.default_behavior, scenario.behavior || %{})
      behavior = %{behavior | workflow_contract: workflow_contract}
      turns = scenario.turns
      seed_messages = seed_messages(scenario.seed_dialogue)
      seed_token_estimate = PromptBudget.messages_tokens(seed_messages)
      prompt_budget = PromptBudget.new(mode: prompt_budget_mode)
      per_turn_requests = max_provider_requests(behavior.workflow_contract)

      %{
        id:
          case_id(corpus.id, scenario.id, workflow_contract, model, requested_workflow_contracts),
        evaluation_kind: "corpus",
        corpus_id: corpus.id,
        corpus_track: corpus.track,
        scenario_id: scenario.id,
        labels: scenario.labels,
        provenance: scenario.provenance,
        expectations: scenario.expectations,
        behavior_mode:
          "#{corpus.track}:#{behavior.workflow_contract}:#{behavior.assistant_profile}",
        workflow_contract: behavior.workflow_contract,
        assistant_profile: assistant_profile_mode(behavior.assistant_profile),
        expertise_mode: behavior.assistant_profile,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: turns,
        prompt_count: length(turns),
        max_provider_requests: per_turn_requests,
        max_case_provider_requests:
          per_turn_requests * length(turns) +
            seed_compaction_provider_requests(
              seed_token_estimate,
              prompt_budget,
              scenario.force_compaction
            ),
        planned_chat_sessions: 1,
        force_compaction: scenario.force_compaction,
        seed_messages: seed_messages,
        seed_message_count: length(seed_messages),
        seed_turn_count: div(length(seed_messages), 2),
        seed_token_estimate: seed_token_estimate
      }
    end
  end

  def safe_summary(corpus) when is_map(corpus) do
    %{
      id: corpus.id,
      version: corpus.version,
      track: corpus.track,
      scenario_count: length(corpus.scenarios),
      default_workflow_contract: corpus.default_behavior.workflow_contract,
      default_assistant_profile: corpus.default_behavior.assistant_profile
    }
  end

  defp scenarios(scenarios) when is_list(scenarios) and scenarios != [] do
    scenarios =
      scenarios
      |> Enum.take(@max_scenarios)
      |> Enum.map(&scenario/1)

    case Enum.find(scenarios, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(scenarios, fn {:ok, scenario} -> scenario end)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp scenarios(_scenarios), do: {:error, :invalid_corpus_scenarios}

  defp scenario(%{} = source) do
    with :ok <- reject_unsafe_keys(source),
         {:ok, id} <- required_string(source, "id"),
         {:ok, turns} <- turns(source["turns"]),
         {:ok, seed_dialogue} <-
           seed_dialogue(source["seed_dialogue"], source["seed_dialogue_profile"]),
         {:ok, scenario_behavior} <- optional_behavior(source["behavior"]) do
      {:ok,
       %{
         id: id,
         labels: string_list(source["labels"]),
         turns: turns,
         seed_dialogue: seed_dialogue,
         force_compaction: boolean(source["force_compaction"]),
         behavior: scenario_behavior,
         expectations: expectations(source["expectations"]),
         provenance: provenance(source["provenance"])
       }}
    end
  end

  defp scenario(_source), do: {:error, :invalid_corpus_scenario}

  defp turns(turns) when is_list(turns) and turns != [] and length(turns) <= @max_turns do
    normalized =
      turns
      |> Enum.map(fn
        turn when is_binary(turn) ->
          turn = String.trim(turn)

          cond do
            turn == "" -> {:error, :blank_corpus_turn}
            String.length(turn) > @max_turn_characters -> {:error, :oversized_corpus_turn}
            true -> {:ok, turn}
          end

        _turn ->
          {:error, :invalid_corpus_turn}
      end)

    case Enum.find(normalized, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(normalized, fn {:ok, turn} -> turn end)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp turns(_turns), do: {:error, :invalid_corpus_turns}

  defp seed_dialogue(nil, profile) when is_binary(profile) do
    profile
    |> string()
    |> generated_seed_dialogue()
  end

  defp seed_dialogue(nil, _profile), do: {:ok, []}

  defp seed_dialogue(messages, _profile)
       when is_list(messages) and length(messages) <= @max_seed_dialogue_messages do
    normalized = Enum.map(messages, &seed_message/1)

    case Enum.find(normalized, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(normalized, fn {:ok, message} -> message end)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp seed_dialogue(_messages, _profile), do: {:error, :invalid_seed_dialogue}

  defp seed_message(%{"role" => role, "content" => content} = source)
       when role in ["user", "assistant"] and is_binary(content) do
    with :ok <- reject_unsafe_keys(source) do
      content = String.trim(content)

      cond do
        content == "" ->
          {:error, :blank_seed_dialogue_message}

        String.length(content) > @max_seed_dialogue_characters ->
          {:error, :oversized_seed_dialogue_message}

        true ->
          {:ok, %{role: role, content: content}}
      end
    end
  end

  defp seed_message(_source), do: {:error, :invalid_seed_dialogue_message}

  defp generated_seed_dialogue("general_store_service_v1") do
    {:ok,
     [
       seed("user", """
       Estoy armando una compra grande para la casa porque el fin de semana vienen familiares y no quiero ir a varias tiendas. Necesito resolver mercado basico, algo para entretener a un nino pequeno, un detalle de ropa comodo y revisar si hay algun accesorio util para el telefono. No tengo una marca fija, pero quiero que me ayudes a no mezclar productos que no tengan evidencia en el catalogo. Si algo no aparece, prefiero que me lo digas de una vez.
       """),
       seed("assistant", """
       Entendido: la compra mezcla varias categorias y conviene separar la decision por uso. Para mercado miraria viveres o productos de consumo; para el nino, opciones de bebes o juguetes si existen; para ropa, algo de uso diario; y para telefono, accesorios reales del catalogo. Mantendre cada recomendacion atada a productos recuperados y, si una categoria no tiene evidencia suficiente, lo dire sin forzarla.
       """),
       seed("user", """
       Primero pense en comprar comida para varios dias, pero no quiero que la conversacion se quede solo en viveres. En la casa hay dos adultos, una persona mayor que prefiere cosas faciles de preparar y un nino que no come picante. Tambien podria comprar frutas si salen opciones frescas, aunque si el catalogo no muestra frescura o disponibilidad no quiero que lo inventes. Para mi es importante que la recomendacion suene como una tienda real y no como una lista generica.
       """),
       seed("assistant", """
       Para esa parte dejaria anotado que el objetivo es mercado familiar sin picante, con prioridad en productos practicos y evidencia de catalogo. Si aparecen frutas o viveres, se pueden comparar por disponibilidad y precio visible; si no aparecen detalles de frescura, solo puedo decir que la tienda muestra el producto, no garantizar estado. Tambien mantengo pendiente que despues quieres revisar bebes, ropa y accesorios, no solo mercado.
       """),
       seed("user", """
       Sobre tecnologia, la persona mayor usa un telefono sencillo y siempre pierde el cargador. No necesito algo gamer ni caro; mas bien un accesorio practico si existe. Pero si el catalogo solo tiene repuestos raros o cosas de computadora, no quiero que me digas que sirve para su telefono sin evidencia. Me interesa que recuerdes esto porque mas adelante voy a pedir comparar por precio y por utilidad, no solo por el producto mas barato.
       """),
       seed("assistant", """
       Queda claro: en tecnologia el objetivo es accesorio practico para telefono sencillo, con cuidado de no asumir compatibilidad. Si luego comparamos, el criterio no sera automaticamente el mas barato; tambien importa utilidad y evidencia de que aplica al uso. Si el catalogo solo muestra repuestos o articulos no relacionados, lo correcto sera decir que no hay una opcion clara y sugerir otra categoria o pedir el tipo de conector.
       """),
       seed("user", """
       Para el nino busco algo seguro y sencillo, mas de entretenerlo un rato que algo electronico. Tiene menos de dos anos, asi que si aparecen juguetes con piezas pequenas o productos para bebes necesito que seas prudente. No me des consejos medicos ni afirmes edades exactas si no estan en el catalogo. Si solo hay una imagen o titulo general, dime que debo confirmar antes de elegirlo.
       """),
       seed("assistant", """
       En la parte infantil se conserva la restriccion de seguridad: menor de dos anos, evitar asumir edad exacta, piezas pequenas o certificaciones si el catalogo no las indica. Una buena respuesta deberia recomendar solo productos recuperados y agregar confirmaciones practicas como edad recomendada, material o supervisacion, sin convertir eso en una garantia. Si no hay evidencia, mejor no recomendar como exacto.
       """),
       seed("user", """
       En ropa no necesito nada formal. Si hay zapatos o ropa casual podria servir, pero no quiero que me preguntes talla a cada rato si todavia estoy explorando. Primero quiero ver si hay algo de uso general que valga la pena. Mas adelante, si ya elijo ropa, ahi si tiene sentido hablar de talla, color y disponibilidad. De momento solo guarda que ropa es una categoria secundaria, no la prioridad de la compra.
       """),
       seed("assistant", """
       Anotado: ropa y calzado quedan como categoria secundaria y exploratoria. No conviene bloquear la conversacion preguntando talla si todavia no hay una opcion concreta. La prioridad sigue siendo mercado familiar, accesorio practico de telefono y algo seguro para el nino. Si luego escoges ropa, ahi si se justifica pedir talla o color para evitar una recomendacion incompleta.
       """),
       seed("user", """
       Tambien vi que la tienda tiene ferreteria, pero no estoy seguro de necesitar herramientas. Tengo una pared con humedad vieja y quizas despues pregunte por pintura o algo para filtracion, aunque no quiero que el asistente invente selladores si realmente la tienda general no tiene eso. Si hay algo relacionado, bien; si no, prefiero una respuesta honesta. Esto es importante porque a veces digo ferreteria y el modelo se emociona recomendando cosas que no existen.
       """),
       seed("assistant", """
       Queda registrado como posible necesidad, no como compra confirmada: pared con humedad vieja y posible interes en pintura o filtracion. La respuesta futura debe revisar evidencia real antes de sugerir ferreteria. Si el catalogo general no contiene sellador, pintura o producto relacionado, lo correcto sera no inventarlo y quizas ofrecer revisar categorias cercanas o pedir mas detalle de superficie solo si hay una opcion viable.
       """),
       seed("user", """
       Hasta ahora mi presupuesto no es cerrado. Para mercado puedo aceptar algo economico si cubre lo basico. Para el accesorio del telefono prefiero algo de mejor valor, porque si lo barato se dana rapido no me sirve. Para el nino prefiero seguridad antes que precio. Para ropa, si sale algo caro no me interesa todavia. Por favor recuerda que precio no significa siempre escoger lo mas barato.
       """),
       seed("assistant", """
       Resumen operativo de criterios: mercado puede priorizar economia; accesorio de telefono debe balancear precio y utilidad; producto infantil prioriza seguridad y confirmaciones; ropa sigue secundaria y sensible a precio alto. Este criterio de precio cambia por categoria, asi que una comparacion futura debe responder a la intencion exacta: barato, mejor valor, premium o comparacion neutral.
       """),
       seed("user", """
       Supongamos que despues yo digo 'compara opciones', necesito que no mezcles frutas con cargadores o juguetes si la pregunta viene de un tema especifico. Si venimos hablando del cargador, compara cargadores o accesorios relacionados; si venimos hablando del nino, compara opciones para el nino. Me molesta cuando el asistente trae productos de otra categoria solo porque tienen precio visible.
       """),
       seed("assistant", """
       Correcto: las comparaciones deben respetar el tema activo. Si el turno actual sigue tecnologia, no se deben mezclar frutas o ropa solo porque tengan precio. Si sigue producto infantil, la comparacion debe mantenerse en opciones infantiles o reconocer falta de evidencia. El precio visible ayuda a comparar, pero no reemplaza la pertinencia de categoria, uso y restricciones ya conversadas.
       """),
       seed("user", """
       Otro detalle: no quiero ver codigos internos. Si el producto tiene un identificador tecnico o algo tipo external_id, no me aporta. Como cliente quiero nombre, precio, moneda si existe, disponibilidad o limitacion, y por que me conviene o no. Si necesitas usar identificadores para seleccionar tarjetas esta bien, pero no los escribas en la respuesta visible.
       """),
       seed("assistant", """
       Entendido. La respuesta visible debe enfocarse en nombre del producto, precio y moneda cuando existan, disponibilidad o limitaciones, y razon practica. Identificadores internos, claves de cita, trazas o codigos de integracion no deben aparecer al cliente. Si se seleccionan tarjetas, esos identificadores quedan para validacion interna, no para explicar la recomendacion.
       """),
       seed("user", """
       Recuerda tambien que quiero una atencion natural. Si ya dije que el nino tiene menos de dos anos, no me preguntes otra vez si es para un adulto. Si ya dije que la persona mayor usa un telefono sencillo, no me preguntes si es para consola gamer. Puedes hacer una pregunta breve si cambia la compatibilidad, pero no repitas preguntas obvias solo para sonar prudente.
       """),
       seed("assistant", """
       La continuidad importante es no repetir preguntas ya respondidas: nino menor de dos anos, telefono sencillo para persona mayor, mercado familiar sin picante, ropa secundaria, ferreteria solo si hay evidencia. Las preguntas de aclaracion deben ser pocas y utiles, por ejemplo tipo de conector, edad recomendada si falta en un producto infantil, o superficie si realmente aparece una opcion de ferreteria.
       """),
       seed("user", """
       Voy a cerrar esta parte de contexto. En el siguiente mensaje quiero que actues como si seguimos en la misma compra grande, pero te enfocare en una categoria concreta. Si hay productos reales, compara con precios; si no hay suficientes, dilo. No cambies a otra categoria solo para llenar la respuesta y no uses datos internos. La idea es que la conversacion larga siga teniendo sentido.
       """),
       seed("assistant", """
       Listo. Para el siguiente turno mantendre la compra grande como contexto, pero usare la categoria concreta que indiques como tema activo. Comparare con precios solo si hay evidencia suficiente y respetare si pides barato, premium, mejor valor o comparacion neutral. Si el catalogo no sostiene una recomendacion, respondere con una limitacion clara en vez de inventar productos.
       """)
     ]}
  end

  defp generated_seed_dialogue(_profile), do: {:error, :invalid_seed_dialogue_profile}

  defp seed(role, content) do
    %{
      role: role,
      content:
        content
        |> String.trim()
        |> String.replace(~r/\s+/, " ")
    }
  end

  defp behavior(%{} = source) do
    with :ok <- reject_unsafe_keys(source) do
      workflow_contract = string(source["workflow_contract"]) || "planned_tool_answer"
      assistant_profile = string(source["assistant_profile"]) || "tenant"

      if workflow_contract == "planned_tool_answer" and
           assistant_profile in ["none", "tenant", "general_store", "hardware_store_niche"] do
        {:ok,
         %{
           workflow_contract: workflow_contract,
           assistant_profile: assistant_profile
         }}
      else
        {:error, :invalid_corpus_behavior}
      end
    end
  end

  defp behavior(_source), do: {:error, :invalid_corpus_behavior}

  defp optional_behavior(nil), do: {:ok, nil}

  defp optional_behavior(%{} = source) do
    behavior(source)
  end

  defp optional_behavior(_source), do: {:error, :invalid_corpus_behavior}

  defp expectations(%{} = source) do
    %{
      "catalog_fit" => string(source["catalog_fit"]) || "unknown",
      "selected_cards" => string(source["selected_cards"]) || "optional",
      "forbidden_visible_identifiers" => forbidden_visible_identifiers(source),
      "price_comparison" => map(source["price_comparison"]),
      "primary_intent" => string(source["primary_intent"])
    }
  end

  defp expectations(_source) do
    %{
      "catalog_fit" => "unknown",
      "selected_cards" => "optional",
      "forbidden_visible_identifiers" => ["external_id", "sku", "citation_key"],
      "price_comparison" => %{},
      "primary_intent" => nil
    }
  end

  defp provenance(%{} = source) do
    source
    |> Map.take(["source", "environment", "session_id", "turn_id", "trace_id", "note"])
    |> Map.new(fn {key, value} -> {key, safe_string_or_nil(value)} end)
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp provenance(_source), do: %{}

  defp reject_unsafe_keys(value), do: reject_unsafe_keys(value, [])

  defp reject_unsafe_keys(%{} = map, path) do
    Enum.reduce_while(map, :ok, fn {key, value}, :ok ->
      key = to_string(key)

      cond do
        key in @unsafe_keys ->
          {:halt, {:error, {:unsafe_corpus_field, Enum.reverse([key | path])}}}

        true ->
          case reject_unsafe_keys(value, [key | path]) do
            :ok -> {:cont, :ok}
            {:error, reason} -> {:halt, {:error, reason}}
          end
      end
    end)
  end

  defp reject_unsafe_keys(values, path) when is_list(values) do
    Enum.reduce_while(values, :ok, fn value, :ok ->
      case reject_unsafe_keys(value, path) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp reject_unsafe_keys(_value, _path), do: :ok

  defp forbidden_visible_identifiers(source) do
    case string_list(source["forbidden_visible_identifiers"]) do
      [] -> ["external_id", "sku", "citation_key"]
      identifiers -> identifiers
    end
  end

  defp required_string(source, key) do
    case string(source[key]) do
      nil -> {:error, {:missing_corpus_field, key}}
      value -> {:ok, value}
    end
  end

  defp string(value) when is_binary(value) do
    value
    |> String.trim()
    |> case do
      "" -> nil
      value -> value
    end
  end

  defp string(_value), do: nil

  defp safe_string_or_nil(value) do
    case string(value) do
      nil -> nil
      value -> String.slice(value, 0, 160)
    end
  end

  defp string_list(values) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(20)
  end

  defp string_list(_values), do: []

  defp map(%{} = value), do: value
  defp map(_value), do: %{}

  defp integer(value, _default) when is_integer(value), do: value
  defp integer(_value, default), do: default

  defp boolean(true), do: true
  defp boolean(_value), do: false

  defp assistant_profile_mode("none"), do: :none
  defp assistant_profile_mode("general_store"), do: :general_store
  defp assistant_profile_mode("hardware_store_niche"), do: :hardware_store_niche
  defp assistant_profile_mode(_mode), do: :tenant

  defp max_provider_requests(workflow_contract),
    do: Workflow.max_provider_requests_per_turn(workflow_contract)

  defp seed_compaction_provider_requests(0, _prompt_budget, _force_compaction?), do: 0

  defp seed_compaction_provider_requests(_seed_token_estimate, _prompt_budget, true), do: 1

  defp seed_compaction_provider_requests(
         seed_token_estimate,
         %PromptBudget{} = prompt_budget,
         _force_compaction?
       ) do
    if seed_token_estimate >= prompt_budget.session_compaction_min_tokens, do: 1, else: 0
  end

  defp workflow_contracts(corpus, scenario, requested_workflow_contracts) do
    case requested_workflow_contracts do
      [] ->
        behavior = Map.merge(corpus.default_behavior, scenario.behavior || %{})
        [behavior.workflow_contract]

      workflow_contracts ->
        workflow_contracts
    end
  end

  defp requested_workflow_contracts(opts) do
    opts
    |> Keyword.get(:workflow_contracts)
    |> case do
      values when is_list(values) ->
        values
        |> Enum.map(&string/1)
        |> Enum.filter(&(&1 == "planned_tool_answer"))
        |> Enum.uniq()

      _other ->
        []
    end
  end

  defp seed_messages(seed_dialogue) do
    Enum.map(seed_dialogue, fn message ->
      %{role: message.role, content: message.content, content_redacted: message.content}
    end)
  end

  defp case_id(corpus_id, scenario_id, _workflow_contract, model, []),
    do: "#{corpus_id}:#{scenario_id}:#{model}"

  defp case_id(corpus_id, scenario_id, workflow_contract, model, _requested_workflows),
    do: "#{corpus_id}:#{scenario_id}:#{workflow_contract}:#{model}"
end
