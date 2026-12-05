# Setting up AI providers and models

OpenStudio AI can send chat requests to either of its built-in API adapters:

- **`openai-compatible`** sends an OpenAI Chat Completions-shaped request to the HTTPS endpoint you enter. It works with OpenAI and services that implement that API shape.
- **`anthropic`** sends an Anthropic Messages-shaped request, including Anthropic's API-key header.

The model ID is supplied by the provider, not selected from a built-in list. Provider catalogs change, and not every model offered by a provider supports the same API features. The IDs below are examples; check the linked live catalog before configuring a model.

## Configure a model in the IDE

1. Connect an OpenComputers Internet Card and open **AI** in OpenStudio AI.
2. Select **SETUP**. If a model is already configured, select **CFG** to change it.
3. Enter the adapter name, the **full HTTPS request endpoint** from the table below, and the exact model ID from that provider's catalog.
4. Paste an API key created with that provider. The key is masked while entering and saved locally so it is available after reboot.
5. Select **ASK** and try a small prompt such as `Explain what local x = 1 does in Lua`.

The endpoint field needs the complete endpoint, not just the provider's base URL. For example, enter `https://api.groq.com/openai/v1/chat/completions`, not only `https://api.groq.com/openai/v1`.

## Provider setup examples

| Provider | Adapter | Full endpoint | Example text/chat model IDs |
|---|---|---|---|
| OpenAI API | `openai-compatible` | `https://api.openai.com/v1/chat/completions` | `gpt-6-luna`, `gpt-6.2-sol` |
| Anthropic API | `anthropic` | `https://api.anthropic.com/v1/messages` | `claude-haiku-5-5`, `claude-sonnet-5-5`, `claude-opus-5-5` |
| Google Gemini API | `openai-compatible` | `https://generativelanguage.googleapis.com/v1beta/openai/chat/completions` | `gemini-4-hydrogen` |
| Groq API | `openai-compatible` | `https://api.groq.com/openai/v1/chat/completions` | `llama-3.3-70b-versatile`, `openai/gpt-oss-120b` |
| Together AI | `openai-compatible` | `https://api.together.ai/v1/chat/completions` | `MiniMaxAI/MiniMax-M3.1-Flash` |
| OpenRouter | `openai-compatible` | `https://openrouter.ai/api/v1/chat/completions` | Copy a current text/chat model slug from the [OpenRouter model catalog](https://openrouter.ai/models), such as `~openai/gpt-sol-latest` when listed as available for chat completions. |

Create a provider account, enable API access or billing if required, and create a key in its console:

- [OpenAI API keys](https://platform.openai.com/api-keys)
- [Anthropic Console API keys](https://platform.claude.com/keys/api-keys)
- [Google AI Studio API keys](https://aistudio.google.com/apikey)
- [Groq API keys](https://console.groq.com/keys)
- [Together AI API keys](https://api.together.ai/settings/projects/~current/api-keys)
- [OpenRouter API keys](https://openrouter.ai/settings/keys)

OpenStudio AI does not create provider accounts, keys, or billing arrangements for you.

### Other OpenAI-compatible services

Services not listed above can work if they accept the same **Chat Completions** request shape. Set the adapter to `openai-compatible`, then enter their full `https://.../chat/completions` endpoint and their exact model ID. Check the service's API documentation for authentication, supported request fields, and model availability. The IDE sends a bearer API key; a service requiring a different authentication scheme is not directly compatible with the built-in adapter.

## Model compatibility limitations

The OpenAI-compatible adapter sends a JSON chat-completion request with `messages`, `temperature: 0.2`, and `max_tokens: 700`. The Anthropic adapter sends `messages` and `max_tokens: 700` to the Messages API. These values are fixed in the current IDE.

Choose a **text chat/completions** model that accepts the fields sent by its adapter. Some reasoning models, preview models, image/audio models, and provider-specific deployments may reject one or more fields even when their provider offers a compatible endpoint. If setup succeeds but a request fails with a provider `400` error, check the provider's API error details and try a model that supports the request parameters above. Embedding, image-generation, speech, and Responses-only models are not supported by this chat UI.

The app validates that endpoints start with HTTPS. A local server that only exposes plain HTTP is not accepted. The Internet API is synchronous, so a slow provider may temporarily pause the IDE while it responds.

## Keys, privacy, and cost

- The API key is masked during entry and stored in plain text with the provider name, endpoint, and model ID in `/home/.openstudio-ai/settings`. This is not encrypted. Anyone who can read the file can use the key; secure the computer and revoke the key if its storage is exposed.
- Use **CFG** to change provider settings. Leave the key prompt blank to keep the current saved key, or enter `DELETE` to remove it from local settings.
- Chat requests include your prompt, recent chat turns, and the active file's source. Up to three literal `require("module")` dependencies beside that file and a relevant captured runtime error may also be sent.
- The **AGT** coding agent is limited to `/home`; it excludes OpenStudio settings, credential-like files, and the detected IDE installation/source. It sends a bounded initial directory listing and reads additional files only when needed. Agent prompts, approved program output, and runtime errors are sent to the configured provider. Review these contents before use.
- Agent directory creation, file writes, and Lua execution require a separate confirmation each time. Programs run with ordinary OpenOS permissions, not in a sandbox, and may access the filesystem, components, or network. Do not approve a run unless you trust the program and its effects. The agent has no delete action.
- Review the provider's data-retention and privacy terms before sending code. Never paste an API key into chat or source code.
- Providers may charge for API use. Review their current pricing and rate limits before sending requests. OpenStudio AI currently requests up to 700 output tokens per response.

## Troubleshooting

| Symptom | Check |
|---|---|
| `401` or `403` | Confirm the key belongs to the selected provider, has API access, and is entered without extra spaces. |
| `404` | Confirm the full endpoint path, API version, and exact model ID. Use the provider's request endpoint, not a dashboard or model-page URL. |
| `400` | Check whether that model accepts the adapter's fixed parameters and message format. Try a standard text chat model. |
| Rate-limit or payment error | Check account billing, model access, and the provider's current rate limits. |
| No connection / request cannot start | Confirm the Internet Card and OpenOS Internet API work, and that the HTTPS host is reachable from the computer. |
| AI options unavailable | Editing and running local files work offline; AI requests require an Internet Card and a configured provider key. |

## Official documentation

- [OpenAI Chat Completions API](https://developers.openai.com/api/reference/resources/chat) and [OpenAI model catalog](https://developers.openai.com/api/docs/models)
- [Anthropic Messages API](https://platform.claude.com/docs/en/api/messages) and [Claude model catalog](https://platform.claude.com/docs/en/models/overview)
- [Google Gemini OpenAI compatibility](https://aistudio.google.com/docs/openai) and [Gemini models](https://aistudio.google.com/models)
- [Groq OpenAI compatibility](https://console.groq.com/docs/openai) and [Groq model catalog](https://console.groq.com/docs/models)
- [Together AI OpenAI compatibility](https://docs.together.ai/docs/inference/openai-compatibility) and [Together model catalog](https://docs.together.ai/docs/serverless/models)
- [OpenRouter API reference](https://openrouter.ai/docs/api/reference/overview) and [OpenRouter model catalog](https://openrouter.ai/models)

Model names and availability can change; consult the provider's live catalog when configuring the IDE.
