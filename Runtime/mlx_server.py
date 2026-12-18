"""Single-model loopback transport for Pi. Paths and model selection stay with the host."""
import hmac
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

import mlx.core as mx
from mlx_lm import load, stream_generate
from mlx_lm.sample_utils import make_logits_processors, make_sampler


def tokenizer_options(model_type):
    options = {"trust_remote_code": False}
    if model_type == "mistral3":
        options["fix_mistral_regex"] = True
    return options


def render_prompt(tokenizer, messages):
    return tokenizer.apply_chat_template(
        messages, tokenize=False, add_generation_prompt=True, enable_thinking=False
    )


def generation_defaults(folder):
    """Optional defaults for user-provided conversions. Only accept sampling fields."""
    path = folder / "generation_config.json"
    try:
        if not path.is_file() or path.stat().st_size > 65536:
            return {}
        config = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(config, dict):
        return {}
    if config.get("do_sample") is False:
        config["temperature"] = 0
    return config


def sampling_options(request, defaults):
    # A catalog profile describes the chat mode Locke actually runs. Conversion
    # metadata may instead describe thinking mode, so don't mix the two.
    settings = request if "temperature" in request else defaults

    def number(key, fallback, low, high):
        value = settings.get(key)
        return value if type(value) in (int, float) and low <= value <= high else fallback

    repeat = number("repeat_penalty", number("repetition_penalty", 1, 0.5, 2), 0.5, 2)
    return {
        "sampler": make_sampler(
            temp=number("temperature", 0.7, 0, 2),
            top_p=number("top_p", 0.95, 0, 1),
            top_k=int(number("top_k", 0, 0, 1000)),
            min_p=number("min_p", 0, 0, 1),
        ),
        "logits_processors": make_logits_processors(
            presence_penalty=number("presence_penalty", 0, -2, 2),
            presence_context_size=128,
            repetition_penalty=None if repeat == 1 else repeat,
            repetition_context_size=128,
        ),
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def authorized(self):
        if hmac.compare_digest(self.headers.get("Authorization", ""), "Bearer " + key):
            return True
        self.send_error(401)
        return False

    def do_GET(self):
        if self.path == "/health" or (self.path == "/v1/models" and self.authorized()):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'{"data":[{"id":"local"}]}')

    def do_POST(self):
        if not self.authorized():
            return
        if self.path != "/v1/chat/completions":
            return self.send_error(404)
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 < length <= 512_000:
            return self.send_error(413)
        request = json.loads(self.rfile.read(length))
        # Pi can send OpenAI text parts. Many MLX templates expect plain strings.
        for message in request["messages"]:
            parts = message.get("content")
            if isinstance(parts, list):
                message["content"] = "\n".join(part["text"] for part in parts if part.get("type") == "text")
        prompt = render_prompt(tokenizer, request["messages"])
        options = sampling_options(request, defaults)
        if request.get("stream") is False:
            # Use engine counters and reset the allocator high-water mark for
            # each pass, even if this model already served a long conversation.
            limit = min(1536, max(1, int(request.get("max_tokens", 64))))
            mx.reset_peak_memory()
            for piece in stream_generate(model, tokenizer, prompt=prompt, max_tokens=limit, **options):
                pass
            count = piece.generation_tokens
            data = json.dumps({"usage": {"prompt_tokens": piece.prompt_tokens}, "timings": {
                "prompt_n": piece.prompt_tokens,
                "prompt_ms": 1000 * piece.prompt_tokens / piece.prompt_tps if piece.prompt_tps > 0 else None,
                "peak_bytes": mx.get_peak_memory(),
                "predicted_n": count,
                "predicted_ms": 1000 * count / piece.generation_tps,
            }}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            for piece in stream_generate(model, tokenizer, prompt=prompt, max_tokens=1536, **options):
                self.emit({"content": piece.text}, None)
            self.emit({}, "stop")
            self.wfile.write(b"data: [DONE]\n\n")
        except (BrokenPipeError, ConnectionResetError):
            return

    def emit(self, delta, reason):
        chunk = {"id": "local", "model": "local", "object": "chat.completion.chunk",
                 "choices": [{"index": 0, "delta": delta, "finish_reason": reason}]}
        self.wfile.write(("data: " + json.dumps(chunk) + "\n\n").encode())


if __name__ == "__main__":
    folder, port, key_file = sys.argv[1:]
    key = Path(key_file).read_text()
    model_type = json.loads((Path(folder) / "config.json").read_text()).get("model_type")
    defaults = generation_defaults(Path(folder))
    model, tokenizer = load(Path(folder), tokenizer_config=tokenizer_options(model_type))
    HTTPServer(("127.0.0.1", int(port)), Handler).serve_forever()
