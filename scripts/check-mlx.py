"""Check pinned MLX architectures and prompts without fetching model weights."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / ".build" / "catalog-metadata"
os.environ["HF_HUB_OFFLINE"] = "1"
sys.path.insert(0, str(ROOT / ".build" / "vendor" / "mlx"))
sys.path.insert(0, str(ROOT / "Runtime"))

from mlx_lm import utils
from mlx_server import generation_defaults, render_prompt, sampling_options, tokenizer_options


def check_sampling():
    with tempfile.TemporaryDirectory() as directory:
        folder = Path(directory)
        assert generation_defaults(folder) == {}
        config = folder / "generation_config.json"
        config.write_text('{"temperature":0.8,"top_k":30,"min_p":0.02,"repetition_penalty":1.05}')
        defaults = generation_defaults(folder)
        with patch("mlx_server.make_sampler") as sampler, patch("mlx_server.make_logits_processors") as processors:
            sampling_options({}, defaults)
            sampler.assert_called_with(temp=0.8, top_p=0.95, top_k=30, min_p=0.02)
            assert processors.call_args.kwargs["repetition_penalty"] == 1.05
            sampling_options(dict(temperature=0.7, top_p=0.8, top_k=20, presence_penalty=1.5), defaults)
            sampler.assert_called_with(temp=0.7, top_p=0.8, top_k=20, min_p=0)
            assert processors.call_args.kwargs["presence_penalty"] == 1.5
            assert processors.call_args.kwargs["repetition_penalty"] is None
            config.write_text('{"do_sample":false,"top_p":42,"top_k":"bad"}')
            sampling_options({}, generation_defaults(folder))
            sampler.assert_called_with(temp=0, top_p=0.95, top_k=0, min_p=0)
        config.write_text("bad data")
        assert generation_defaults(folder) == {}


def fetch(entry, asset):
    """Cache only verified tokenizer and configuration files, shared across variants."""
    name = asset["name"]
    if Path(name).name != name or not name.endswith((".json", ".txt", ".jinja", ".model")):
        raise ValueError(f"Unexpected metadata file {name}")
    digest = asset["sha256"]
    destination = CACHE / digest
    if destination.exists() and hashlib.sha256(destination.read_bytes()).hexdigest() == digest:
        return destination
    url = f"https://huggingface.co/{entry['repository']}/resolve/{entry['revision']}/{name}"
    data = subprocess.check_output([
        "curl", "-fsSL", "--proto", "=https", "--retry", "2", "--max-filesize", str(asset["bytes"]), url
    ])
    if len(data) != asset["bytes"] or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"Unexpected contents for {name}")
    destination.write_bytes(data)
    return destination


def check(entry, folder):
    for asset in entry["files"]:
        if not asset["name"].endswith(".safetensors"):
            (folder / asset["name"]).symlink_to(fetch(entry, asset))
    config = utils.load_config(folder)
    if config.get("model_file"):
        raise ValueError("Model requires custom code")
    # Resolve the same architecture and configuration as mlx_lm.load without
    # allocating tensors. Checking just the model_type misses unsupported layers.
    _, arguments = utils._get_classes(config=config)
    arguments.from_dict(config)
    tokenizer = utils.load_tokenizer(folder, tokenizer_options(config["model_type"]))
    messages = [
        {"role": "system", "content": "Keep replies short."},
        {"role": "user", "content": "Plan a picnic."},
        {"role": "assistant", "content": "Bring a blanket."},
        {"role": "user", "content": "What should we eat?"},
    ]
    prompt = render_prompt(tokenizer, messages)
    positions = [prompt.index(m["content"]) for m in messages]
    if positions != sorted(positions) or not tokenizer.encode(prompt):
        raise ValueError("Chat template changed the order of the conversation")
    sampling_options(entry["sampling"], generation_defaults(folder))


if __name__ == "__main__":
    check_sampling()
    CACHE.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((ROOT / "Sources/LockeRuntime/Models.json").read_text())
    entries = [e for e in manifest["models"] if e["engine"] == "mlx"]
    failures = 0
    for entry in entries:
        try:
            with tempfile.TemporaryDirectory() as directory:
                check(entry, Path(directory))
        except Exception as error:
            failures += 1
            print(f"{entry['name']} failed: {error}", file=sys.stderr)
    print(f"{len(entries) - failures}/{len(entries)} MLX configurations and chat templates passed.")
    sys.exit(1 if failures or not entries else 0)
