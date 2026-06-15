defmodule AgenticAssistantPlatformVe.Repo.Migrations.Phase50RecursivelyScrubLlmAttemptContextManifests do
  use Ecto.Migration

  def up do
    execute("""
    CREATE FUNCTION phase50_scrub_manifest_jsonb(input_value jsonb)
    RETURNS jsonb
    LANGUAGE plpgsql
    IMMUTABLE
    AS $$
    DECLARE
      result jsonb;
      entry record;
      item jsonb;
      normalized_key text;
    BEGIN
      IF input_value IS NULL THEN
        RETURN '{}'::jsonb;
      END IF;

      CASE jsonb_typeof(input_value)
        WHEN 'object' THEN
          result := '{}'::jsonb;

          FOR entry IN
            SELECT object_entry.key AS entry_key, object_entry.value AS entry_value
            FROM jsonb_each(input_value) AS object_entry
          LOOP
            normalized_key := lower(left(entry.entry_key, 120));

            IF normalized_key IN (
              'cached_tokens',
              'completion_tokens',
              'completion_tokens_details',
              'input_token_estimate',
              'input_tokens',
              'max_completion_tokens',
              'max_output_tokens',
              'max_tokens',
              'output_tokens',
              'prompt_token_estimate',
              'prompt_tokens',
              'prompt_tokens_details',
              'reasoning_tokens',
              'summary_max_tokens',
              'token_count',
              'token_estimate',
              'tool_token_estimate',
              'total_tokens'
            ) THEN
              result := result || jsonb_build_object(
                entry.entry_key,
                phase50_scrub_manifest_jsonb(entry.entry_value)
              );
            ELSIF normalized_key IN (
              'content',
              'content_redacted',
              'prompt',
              'prompts',
              'raw_content',
              'raw_prompt',
              'raw_text',
              'raw_messages',
              'raw_transcript',
              'messages',
              'request',
              'response',
              'request_body',
              'response_body',
              'provider_request',
              'provider_response',
              'provider_request_body',
              'provider_response_body',
              'body',
              'headers',
              'reasoning',
              'hidden_reasoning',
              'reasoning_content',
              'reasoning_details',
              'reasoning_trace',
              'thinking',
              'thoughts'
            ) OR normalized_key ~* '(authorization|api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|secret|password|credential|cookie|set-cookie|bearer)'
              OR normalized_key ~* '(^|[_-])token($|[_-])' THEN
              CONTINUE;
            ELSE
              result := result || jsonb_build_object(
                entry.entry_key,
                phase50_scrub_manifest_jsonb(entry.entry_value)
              );
            END IF;
          END LOOP;

          RETURN result;

        WHEN 'array' THEN
          result := '[]'::jsonb;

          FOR item IN
            SELECT array_entry.value
            FROM jsonb_array_elements(input_value) AS array_entry
          LOOP
            result := result || jsonb_build_array(phase50_scrub_manifest_jsonb(item));
          END LOOP;

          RETURN result;

        ELSE
          RETURN input_value;
      END CASE;
    END;
    $$;
    """)

    execute("""
    UPDATE llm_attempt_context_manifests
    SET
      layers = COALESCE(
        ARRAY(
          SELECT jsonb_strip_nulls(
            jsonb_build_object(
              'name', raw_layer->'name',
              'layer_id', raw_layer->'layer_id',
              'owner', raw_layer->'owner',
              'phase', raw_layer->'phase',
              'tier', raw_layer->'tier',
              'format', raw_layer->'format',
              'persistence_policy', raw_layer->'persistence_policy',
              'token_estimate', raw_layer->'token_estimate',
              'messages', COALESCE(
                (
                  SELECT jsonb_agg(
                    jsonb_strip_nulls(
                      jsonb_build_object(
                        'role', raw_message->'role',
                        'content_sha256', raw_message->'content_sha256',
                        'layer_id', raw_message->'layer_id',
                        'layer_version', raw_message->'layer_version',
                        'tier', raw_message->'tier',
                        'format', raw_message->'format',
                        'persistence_policy', raw_message->'persistence_policy',
                        'token_estimate', raw_message->'token_estimate',
                        'source_metadata',
                          phase50_scrub_manifest_jsonb(
                            COALESCE(raw_message->'source_metadata', '{}'::jsonb)
                          )
                      )
                    )
                  )
                  FROM jsonb_array_elements(
                    CASE
                      WHEN jsonb_typeof(raw_layer->'messages') = 'array'
                        THEN raw_layer->'messages'
                      ELSE '[]'::jsonb
                    END
                  ) AS raw_message
                ),
                '[]'::jsonb
              )
            )
          )
          FROM unnest(COALESCE(layers, ARRAY[]::jsonb[])) AS raw_layer
          WHERE jsonb_typeof(raw_layer) = 'object'
        ),
        ARRAY[]::jsonb[]
      ),
      source_tokens = phase50_scrub_manifest_jsonb(COALESCE(source_tokens, '{}'::jsonb)),
      memory_snapshot = phase50_scrub_manifest_jsonb(COALESCE(memory_snapshot, '{}'::jsonb)),
      summary_snapshot = phase50_scrub_manifest_jsonb(COALESCE(summary_snapshot, '{}'::jsonb)),
      transcript_range = phase50_scrub_manifest_jsonb(COALESCE(transcript_range, '{}'::jsonb)),
      recall = phase50_scrub_manifest_jsonb(COALESCE(recall, '{}'::jsonb)),
      metadata = phase50_scrub_manifest_jsonb(COALESCE(metadata, '{}'::jsonb))
    """)

    execute("""
    UPDATE llm_attempt_io_audits
    SET
      request_json_redacted = '{}'::jsonb,
      response_json_redacted = '{}'::jsonb,
      error_json_redacted = '{}'::jsonb
    WHERE
      request_json_redacted <> '{}'::jsonb
      OR response_json_redacted <> '{}'::jsonb
      OR error_json_redacted <> '{}'::jsonb
    """)

    execute("DROP FUNCTION phase50_scrub_manifest_jsonb(jsonb)")
  end

  def down do
    :ok
  end
end
