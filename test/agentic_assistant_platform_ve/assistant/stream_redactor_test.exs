defmodule AgenticAssistantPlatformVe.Assistant.StreamRedactorTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.Chat.Redactor

  test "all split positions preserve whole-output redaction without exposing a match prefix" do
    for text <- [
          "Correo synthetic@example.com y listo",
          "password : synthetic-private, fin",
          "Bearer synthetic-token-value fin",
          "xBearer abcdefgh fin",
          "api_key = 1234 5678 9012 final",
          "Tel +58 (412) 123-4567 fin",
          "Precio USD 12.00 y disponible",
          "normal token sin asignacion y final"
        ] do
      {expected, _} = Redactor.redact(text)

      for cut <- 0..byte_size(text) do
        <<one::binary-size(cut), two::binary>> = text
        {first, pending} = Redactor.stream_push("", one)
        {second, pending} = Redactor.stream_push(pending, two)
        {last, _} = Redactor.redact(pending)
        assert first <> second <> last == expected

        for secret <- [
              "synthetic@example.com",
              "synthetic-private",
              "synthetic-token-value",
              "+58 (412) 123-4567"
            ] do
          refute first =~ secret
          refute second =~ secret
        end
      end
    end
  end

  test "ordinary complete words can stream while the last partial token waits" do
    assert {"Hola de ", "prueba"} = Redactor.stream_push("Hola", " de prueba")
  end
end
