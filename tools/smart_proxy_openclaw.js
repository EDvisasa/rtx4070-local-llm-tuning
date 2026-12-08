const http = require('http');

const CONFIG = {
  TARGET_HOST: '127.0.0.1',
  TARGET_PORT: 8080,
  PROXY_PORT: 8087,
};

/**
 * Build the XML tools prompt specification expected by Qwen/Bonsai models.
 */
function buildToolsPrompt(tools) {
  let toolsText = '# Tools\n\nYou have access to the following functions:\n\n<tools>';
  for (const tool of tools) {
    toolsText += '\n' + JSON.stringify(tool);
  }
  toolsText += '\n</tools>\n\n' +
    'If you choose to call a function ONLY reply in the following format with NO suffix:\n\n' +
    '<tool_call>\n' +
    '<function=example_function_name>\n' +
    '<parameter=example_parameter_1>\n' +
    'value_1\n' +
    '</parameter>\n' +
    '<parameter=example_parameter_2>\n' +
    'This is the value for the second parameter\n' +
    'that can span\n' +
    'multiple lines\n' +
    '</parameter>\n' +
    '</function>\n' +
    '</tool_call>\n\n' +
    '<IMPORTANT>\n' +
    'Reminder:\n' +
    '- Function calls MUST follow the specified format: an inner <function=...></function> block must be nested within <tool_call></tool_call> XML tags\n' +
    '- Required parameters MUST be specified\n' +
    '- You may provide optional reasoning for your function call in natural language BEFORE the function call, but NOT after\n' +
    '- If there is no function call available, answer the question like normal with your current knowledge and do not tell the user about function calls\n' +
    '</IMPORTANT>';
  return toolsText;
}

/**
 * Preprocess client request body:
 * 1. Convert OpenAI `tools` array into Qwen-style XML injected into the system message.
 * 2. Force non-streaming to llama-server so the proxy can intercept and parse full responses.
 */
function preprocessRequestBody(rawBody) {
  let isStream = false;
  let proxyBody = rawBody;

  if (!rawBody) {
    return { proxyBody, isStream };
  }

  try {
    const parsed = JSON.parse(rawBody);

    // Force non-streaming to backend for reliable tool_call interception
    if (parsed.stream) {
      isStream = true;
      parsed.stream = false;
    }

    // Inject tools definition into the system message if tools are provided
    if (Array.isArray(parsed.tools) && parsed.tools.length > 0) {
      const toolsText = buildToolsPrompt(parsed.tools);

      if (Array.isArray(parsed.messages) && parsed.messages.length > 0) {
        if (parsed.messages[0].role === 'system') {
          parsed.messages[0].content = toolsText + '\n\n' + (parsed.messages[0].content || '');
        } else {
          parsed.messages.unshift({
            role: 'system',
            content: toolsText,
          });
        }
      }

      // Remove tools array so llama.cpp doesn't force grammar constraints
      delete parsed.tools;
    }

    proxyBody = JSON.stringify(parsed);
  } catch (err) {
    console.error('[Proxy] Failed to parse request JSON:', err);
  }

  return { proxyBody, isStream };
}

/**
 * Extract Qwen/Bonsai <tool_call> XML tags from response content
 * and transform them into OpenAI-compatible `tool_calls` structures.
 */
function parseToolCalls(content) {
  const toolCallRegex = /<tool_call>\s*<function=([^>]+)>\s*([\s\S]*?)<\/function>\s*<\/tool_call>/g;
  const paramRegex = /<parameter=([^>]+)>([\s\S]*?)<\/parameter>/g;

  const toolCalls = [];
  let cleanContent = content;
  let match;

  while ((match = toolCallRegex.exec(content)) !== null) {
    const funcName = match[1].trim();
    const paramsStr = match[2];
    const args = {};
    let pMatch;

    while ((pMatch = paramRegex.exec(paramsStr)) !== null) {
      const paramName = pMatch[1].trim();
      let val = pMatch[2].trim();

      // Safely parse JSON if value is an array or object
      if (val.startsWith('[') || val.startsWith('{')) {
        try {
          val = JSON.parse(val);
        } catch (_) {
          // Keep raw string on parse error
        }
      }
      args[paramName] = val;
    }

    toolCalls.push({
      id: 'call_' + Math.random().toString(36).substring(2, 9),
      type: 'function',
      function: {
        name: funcName,
        arguments: JSON.stringify(args),
      },
    });

    // Remove the raw tool_call XML block from user-visible content
    cleanContent = cleanContent.replace(match[0], '');
  }

  return { toolCalls, cleanContent };
}

/**
 * Send parsed completion as a simulated SSE stream to clients expecting `stream: true`.
 */
function sendSseStream(res, parsedRes, toolCalls) {
  res.writeHead(200, {
    'Content-Type': 'text/event-stream',
    'Cache-Control': 'no-cache',
    'Connection': 'keep-alive',
  });

  const baseChunk = {
    id: parsedRes.id || 'chatcmpl-123',
    object: 'chat.completion.chunk',
    created: parsedRes.created || Math.floor(Date.now() / 1000),
    model: parsedRes.model,
  };

  // 1. Send content delta
  const contentChunk = {
    ...baseChunk,
    choices: [{
      index: 0,
      delta: { content: parsedRes.choices[0]?.message?.content || '' },
      finish_reason: null,
    }],
  };
  res.write(`data: ${JSON.stringify(contentChunk)}\n\n`);

  // 2. Send tool_calls delta or final stop chunk
  if (toolCalls.length > 0) {
    const toolsChunk = {
      ...baseChunk,
      choices: [{
        index: 0,
        delta: {
          tool_calls: toolCalls.map((tc, i) => ({
            index: i,
            id: tc.id,
            type: tc.type,
            function: {
              name: tc.function.name,
              arguments: tc.function.arguments,
            },
          })),
        },
        finish_reason: 'tool_calls',
      }],
    };
    res.write(`data: ${JSON.stringify(toolsChunk)}\n\n`);
  } else {
    const endChunk = {
      ...baseChunk,
      choices: [{
        index: 0,
        delta: {},
        finish_reason: 'stop',
      }],
    };
    res.write(`data: ${JSON.stringify(endChunk)}\n\n`);
  }

  // 3. Close SSE stream
  res.write('data: [DONE]\n\n');
  res.end();
}

/**
 * Send standard application/json response.
 */
function sendJsonResponse(res, statusCode, data) {
  const body = typeof data === 'string' ? data : JSON.stringify(data);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

// Create and start HTTP proxy server
const server = http.createServer((req, res) => {
  let rawBody = '';

  req.on('data', chunk => {
    rawBody += chunk;
  });

  req.on('end', () => {
    const { proxyBody, isStream } = preprocessRequestBody(rawBody);

    const proxyReq = http.request(
      {
        hostname: CONFIG.TARGET_HOST,
        port: CONFIG.TARGET_PORT,
        path: req.url,
        method: req.method,
        headers: {
          ...req.headers,
          'content-length': Buffer.byteLength(proxyBody),
        },
      },
      (proxyRes) => {
        let resBody = '';

        proxyRes.on('data', chunk => {
          resBody += chunk;
        });

        proxyRes.on('end', () => {
          // If backend returns an error status (4xx/5xx), pass through directly
          if (proxyRes.statusCode !== 200) {
            res.writeHead(proxyRes.statusCode, proxyRes.headers);
            res.end(resBody);
            return;
          }

          try {
            const parsedRes = JSON.parse(resBody);

            // Defensive guard: pass through non-chat responses (e.g. /models, embeddings, health)
            if (!parsedRes.choices || !Array.isArray(parsedRes.choices)) {
              sendJsonResponse(res, 200, resBody);
              return;
            }

            const rawContent = parsedRes.choices[0]?.message?.content || '';
            const { toolCalls, cleanContent } = parseToolCalls(rawContent);

            if (toolCalls.length > 0) {
              parsedRes.choices[0].message.tool_calls = toolCalls;
            }
            parsedRes.choices[0].message.content = cleanContent;

            if (isStream) {
              sendSseStream(res, parsedRes, toolCalls);
            } else {
              sendJsonResponse(res, 200, parsedRes);
            }
          } catch (err) {
            console.error('[Proxy] Error processing response:', err);
            sendJsonResponse(res, 500, { error: 'Internal Proxy Error' });
          }
        });
      }
    );

    proxyReq.on('error', (err) => {
      console.error('[Proxy] Connection error:', err.message);
      res.statusCode = 502;
      res.end('Bad Gateway');
    });

    proxyReq.write(proxyBody);
    proxyReq.end();
  });
});

server.on('error', (err) => {
  if (err.code === 'EADDRINUSE') {
    console.log(`[Proxy] Port ${CONFIG.PROXY_PORT} is already in use. Skipping duplicate startup.`);
    process.exit(0);
  } else {
    throw err;
  }
});

server.listen(CONFIG.PROXY_PORT, () => {
  console.log(`[Proxy] Smart proxy listening on port ${CONFIG.PROXY_PORT} -> forwarding to ${CONFIG.TARGET_HOST}:${CONFIG.TARGET_PORT}`);
});
