defmodule AgenticAssistantPlatformVe.Repo.Migrations.Phase50ScrubLlmAttemptContextManifestLayers do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE llm_attempt_context_manifests
    SET
      layers = COALESCE(
        ARRAY(
          SELECT
            (
              raw_layer
              - 'content'
              - 'content_redacted'
              - 'prompt'
              - 'prompts'
              - 'raw_content'
              - 'raw_prompt'
              - 'raw_messages'
              - 'raw_transcript'
              - 'request'
              - 'response'
              - 'request_body'
              - 'response_body'
              - 'provider_request'
              - 'provider_response'
              - 'provider_request_body'
              - 'provider_response_body'
              - 'body'
              - 'headers'
              - 'authorization'
              - 'reasoning'
              - 'hidden_reasoning'
            )
            || jsonb_build_object(
              'messages',
              COALESCE(
                (
                  SELECT jsonb_agg(
                    raw_message
                    - 'content'
                    - 'content_redacted'
                    - 'prompt'
                    - 'prompts'
                    - 'raw_content'
                    - 'raw_prompt'
                    - 'raw_messages'
                    - 'raw_transcript'
                    - 'request'
                    - 'response'
                    - 'request_body'
                    - 'response_body'
                    - 'provider_request'
                    - 'provider_response'
                    - 'provider_request_body'
                    - 'provider_response_body'
                    - 'body'
                    - 'headers'
                    - 'authorization'
                    - 'reasoning'
                    - 'hidden_reasoning'
                  )
                  FROM jsonb_array_elements(COALESCE(raw_layer->'messages', '[]'::jsonb)) AS raw_message
                ),
                '[]'::jsonb
              )
            )
          FROM unnest(layers) AS raw_layer
        ),
        ARRAY[]::jsonb[]
      ),
      recall = recall
        - 'fragments'
        - 'content'
        - 'content_redacted'
        - 'raw_transcript'
        - 'raw_messages',
      metadata = metadata
        - 'content'
        - 'content_redacted'
        - 'prompt'
        - 'prompts'
        - 'raw_content'
        - 'raw_prompt'
        - 'raw_messages'
        - 'raw_transcript'
        - 'request'
        - 'response'
        - 'request_body'
        - 'response_body'
        - 'provider_request'
        - 'provider_response'
        - 'provider_request_body'
        - 'provider_response_body'
        - 'body'
        - 'headers'
        - 'authorization'
        - 'reasoning'
        - 'hidden_reasoning'
    WHERE
      layers::text ILIKE '%content%'
      OR layers::text ILIKE '%prompt%'
      OR layers::text ILIKE '%reasoning%'
      OR layers::text ILIKE '%authorization%'
      OR recall ? 'fragments'
      OR metadata ?| ARRAY[
        'content',
        'content_redacted',
        'prompt',
        'prompts',
        'raw_content',
        'raw_prompt',
        'raw_messages',
        'raw_transcript',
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
        'authorization',
        'reasoning',
        'hidden_reasoning'
      ]
    """)
  end

  def down do
    :ok
  end
end
