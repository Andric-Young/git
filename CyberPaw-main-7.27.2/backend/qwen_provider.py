"""Qwen-Image-backed pet asset generation for CyberPaw."""

from __future__ import annotations

import asyncio
import base64
import hashlib
import io
import os
import time
import uuid
from pathlib import Path
from typing import Any

import httpx
from PIL import Image


MOOD_DIRECTIONS = {
    "idle": "relaxed standing idle pose, knees slightly bent, chest open, friendly alert expression",
    "focused": "deeply focused action pose, body leaning far forward, both arms actively holding and studying a tiny checklist, intense attentive expression",
    "encouraging": "move the character's existing right arm into one clear overhead waving pose; keep the existing left arm relaxed beside the body; broad supportive smile; exactly the same number of arms, hands, fingers, and legs as the reference",
    "celebrating": "move the character's two existing arms upward into one joyful celebration pose and bend the two existing legs slightly for a jump; open excited smile; exactly two arms with exactly two hands and exactly two legs; never duplicate or add a limb",
    "sleepy": "exaggerated drowsy pose, body slumped strongly to one side, head drooping, arms hanging loosely, eyes almost closed",
}


class QwenGenerationProvider:
    """Creates a canonical character, five consistent poses, and animated GIFs."""

    def __init__(self, generated_root: Path) -> None:
        self.generated_root = generated_root
        self.api_key = os.environ["DASHSCOPE_API_KEY"]
        self.model = os.getenv("QWEN_IMAGE_MODEL", "qwen-image-2.0-pro")
        try:
            self.api_url = os.environ["QWEN_IMAGE_API_URL"]
        except KeyError as error:
            raise RuntimeError(
                "QWEN_IMAGE_API_URL is required and must contain your Model Studio Workspace ID"
            ) from error
        self.timeout = float(os.getenv("QWEN_IMAGE_TIMEOUT_SECONDS", "300"))
        self.min_request_interval = float(
            os.getenv("QWEN_MIN_REQUEST_INTERVAL_SECONDS", "31")
        )
        self.max_rate_limit_retries = int(os.getenv("QWEN_RATE_LIMIT_RETRIES", "4"))
        self._request_lock = asyncio.Lock()
        self._last_request_at = 0.0

    async def generate(self, job_id: str, payload: Any, base_url: str) -> None:
        # Imported lazily to avoid a module cycle with backend.main.
        from backend.main import JOBS

        job = JOBS[job_id]
        version = f"v-{int(time.time())}-{uuid.uuid4().hex[:6]}"
        output_dir = self.generated_root / payload.profileID / version
        output_dir.mkdir(parents=True, exist_ok=False)

        reference = self._previous_reference(payload)
        prompt = payload.visualDescription.strip()
        if payload.refinementPrompt:
            prompt += f"\nRequested refinement: {payload.refinementPrompt.strip()}"

        try:
            job.update(status="generating", progress=0.16)
            if reference is None:
                reference = await self._generate_image(
                    self._canonical_prompt(prompt, payload.species)
                )
            else:
                reference = await self._edit_image(
                    reference,
                    self._canonical_prompt(prompt, payload.species, refinement=True),
                )
            (output_dir / "reference.png").write_bytes(reference)

            assets: dict[str, dict[str, str]] = {}
            job.update(status="animating", progress=0.30)
            for index, (mood, direction) in enumerate(MOOD_DIRECTIONS.items()):
                if job.get("cancelled"):
                    return
                pose = await self._edit_image(reference, self._pose_prompt(direction))
                pose = await asyncio.to_thread(self._remove_chroma_background, pose)
                gif_path = output_dir / f"{mood}.gif"
                await asyncio.to_thread(self._make_gif, pose, gif_path, mood)
                assets[mood] = {
                    "url": f"{base_url}generated/{payload.profileID}/{version}/{mood}.gif",
                    "checksum": self._sha256(gif_path),
                }
                job["progress"] = 0.35 + ((index + 1) / len(MOOD_DIRECTIONS)) * 0.48

            job.update(status="validating", progress=0.90)
            await asyncio.to_thread(self._validate_assets, output_dir)
            job.update(
                status="ready",
                progress=1.0,
                manifest={
                    "version": version,
                    "assets": assets,
                    "sourcePrompt": prompt,
                    "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                },
            )
        except Exception:
            # A failed version is never activated by the client. Keep its files for
            # debugging, but do not expose a partial manifest.
            raise

    def _previous_reference(self, payload: Any) -> bytes | None:
        if not payload.previousVersion:
            return None
        version_dir = self.generated_root / payload.profileID / payload.previousVersion
        reference = version_dir / "reference.png"
        if reference.is_file():
            return reference.read_bytes()
        idle = version_dir / "idle.gif"
        if idle.is_file():
            with Image.open(idle) as image:
                output = io.BytesIO()
                image.seek(0)
                image.convert("RGBA").save(output, format="PNG")
                return output.getvalue()
        raise ValueError("Previous pet version is unavailable for refinement")

    async def _generate_image(self, prompt: str) -> bytes:
        return await self._call_qwen([{"text": prompt}])

    async def _edit_image(self, source: bytes, prompt: str) -> bytes:
        encoded = base64.b64encode(source).decode("ascii")
        return await self._call_qwen(
            [
                {"image": f"data:image/png;base64,{encoded}"},
                {"text": prompt},
            ]
        )

    async def _call_qwen(self, content: list[dict[str, str]]) -> bytes:
        headers = {
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json",
        }
        body = {
            "model": self.model,
            "input": {"messages": [{"role": "user", "content": content}]},
            "parameters": {
                "n": 1,
                "negative_prompt": (
                    "multiple characters, text, logo, watermark, scenery, complex background, "
                    "cropped body, low resolution, malformed limbs, extra limbs, extra arms, extra hands, "
                    "extra legs, duplicated arms, duplicated hands, duplicated fingers, overlapping hands, "
                    "detached limbs, phantom limbs, blurry details"
                ),
                "prompt_extend": False,
                "watermark": False,
                "size": "1024*1024",
                "seed": int(os.getenv("QWEN_IMAGE_SEED", "441")),
            },
        }
        async with self._request_lock:
            elapsed = time.monotonic() - self._last_request_at
            if elapsed < self.min_request_interval:
                await asyncio.sleep(self.min_request_interval - elapsed)
            async with httpx.AsyncClient(timeout=self.timeout) as client:
                for attempt in range(self.max_rate_limit_retries + 1):
                    response = await client.post(self.api_url, headers=headers, json=body)
                    self._last_request_at = time.monotonic()
                    if response.status_code != 429 or attempt == self.max_rate_limit_retries:
                        break
                    retry_after = response.headers.get("Retry-After")
                    try:
                        delay = max(self.min_request_interval, float(retry_after or 0))
                    except ValueError:
                        delay = self.min_request_interval
                    await asyncio.sleep(delay)
        if response.is_error:
            try:
                detail = response.json().get("message", response.text)
            except ValueError:
                detail = response.text
            raise RuntimeError(f"Qwen Image API returned {response.status_code}: {detail[:500]}")
        try:
            payload = response.json()
            image_url = payload["output"]["choices"][0]["message"]["content"][0]["image"]
        except (KeyError, IndexError, TypeError, ValueError) as error:
            detail = response.json().get("message", "no image URL returned")
            raise RuntimeError(f"Qwen Image API returned no valid image: {detail}") from error
        async with httpx.AsyncClient(timeout=60, follow_redirects=True) as client:
            image_response = await client.get(image_url)
            image_response.raise_for_status()
            if len(image_response.content) > 20_000_000:
                raise RuntimeError("Qwen generated image exceeds 20 MB")
            return image_response.content

    @staticmethod
    def _canonical_prompt(description: str, species: str, refinement: bool = False) -> str:
        instruction = "Preserve the exact identity, silhouette, facial features, materials, and palette of the input character." if refinement else "Design one original character from this description."
        return (
            f"{instruction}\nCharacter description: {description}\nSpecies hint: {species}.\n"
            "Create a polished cute 2D productivity companion for an iOS app. Full body, centered, "
            "single character only, readable silhouette, soft game-sprite illustration, no text, no border, "
            "biped anatomy with exactly two arms, exactly two hands, and exactly two legs; all limbs clearly visible; "
            "no scenery, no floor. Use a perfectly flat solid #FF00FF magenta background with no shadow or "
            "gradient; do not use magenta anywhere on the character. Keep generous padding around the body."
        )

    @staticmethod
    def _pose_prompt(direction: str) -> str:
        return (
            "Use the input as the authoritative character reference. Preserve the exact same character identity, "
            "body proportions, face, colors, accessories, texture, illustration style, and anatomy. Reposition the "
            "existing limbs; never create, duplicate, split, detach, or invent any arm, hand, finger, or leg. The "
            "output must contain exactly two arms, two hands, and two legs, matching the reference. Change only the pose to: "
            f"{direction}. Make the action unmistakable at thumbnail size: use an exaggerated game-animation "
            "keyframe, strong line of action, clearly separated limbs, and a silhouette visibly different from idle. "
            "Do not add drawn motion lines, afterimages, ghost limbs, or duplicated silhouettes. Full body, centered, "
            "single character, no extra objects except the explicitly requested "
            "tiny prop, no text, no scenery. Use a perfectly flat solid #FF00FF magenta background with no "
            "shadow or gradient; do not use magenta anywhere on the character. Keep generous padding."
        )

    @staticmethod
    def _remove_chroma_background(png: bytes) -> bytes:
        """Turns Qwen's requested magenta backdrop into alpha."""
        with Image.open(io.BytesIO(png)) as source:
            image = source.convert("RGBA")
        pixels = image.load()
        for y in range(image.height):
            for x in range(image.width):
                red, green, blue, alpha = pixels[x, y]
                dominance = min(red - green, blue - green)
                if red > 150 and blue > 150 and dominance > 45:
                    # Feather antialiased edges rather than leaving a purple halo.
                    strength = min(255, max(0, (dominance - 45) * 4))
                    new_alpha = alpha * (255 - strength) // 255
                    pixels[x, y] = (red, green, blue, new_alpha)
        output = io.BytesIO()
        image.save(output, format="PNG")
        return output.getvalue()

    @staticmethod
    def _make_gif(png: bytes, destination: Path, mood: str) -> None:
        with Image.open(io.BytesIO(png)) as source:
            image = source.convert("RGBA")
        bounds = image.getchannel("A").getbbox()
        if bounds:
            image = image.crop(bounds)
        image.thumbnail((390, 390), Image.Resampling.LANCZOS)
        canvas_size = (512, 512)
        # dx, dy, horizontal scale, vertical scale, rotation, duration (ms).
        # Each mood has a distinct animation rhythm instead of a generic bob.
        motion = {
            "idle": [
                (0, 4, 1.02, 0.97, 0, 150),
                (0, 0, 1.00, 1.00, -1, 150),
                (0, -5, 0.98, 1.04, 0, 150),
                (0, 0, 1.00, 1.00, 1, 150),
            ],
            "focused": [
                (5, 3, 1.03, 0.97, 4, 180),
                (10, -3, 0.99, 1.03, 7, 180),
                (6, 1, 1.02, 0.98, 4, 180),
                (11, -4, 0.99, 1.04, 7, 180),
            ],
            "encouraging": [
                (-13, 3, 1.04, 0.96, -9, 105),
                (10, -8, 0.97, 1.06, 8, 105),
                (-8, -3, 1.01, 1.01, -6, 105),
                (12, -10, 0.96, 1.07, 10, 105),
                (-10, 0, 1.03, 0.98, -8, 105),
                (0, 2, 1.00, 1.00, 0, 160),
            ],
            "celebrating": [
                (0, 18, 1.13, 0.82, 0, 110),
                (-5, -20, 0.94, 1.12, -5, 90),
                (4, -65, 0.88, 1.18, 5, 130),
                (0, -88, 0.92, 1.15, 0, 150),
                (-4, -58, 0.91, 1.16, -5, 110),
                (5, -16, 0.97, 1.08, 5, 90),
                (0, 20, 1.16, 0.80, 0, 130),
                (0, 4, 1.02, 0.98, 0, 150),
            ],
            "sleepy": [
                (-7, 4, 1.02, 0.98, -7, 240),
                (-12, 8, 1.04, 0.95, -11, 260),
                (-8, 5, 1.02, 0.98, -7, 240),
                (1, 2, 1.00, 1.00, 2, 260),
                (6, 5, 1.02, 0.98, 7, 240),
                (0, 2, 1.00, 1.00, 1, 260),
            ],
        }[mood]
        rgba_frames: list[Image.Image] = []
        durations: list[int] = []
        baseline = 476
        for dx, dy, scale_x, scale_y, rotation, duration in motion:
            width = max(1, round(image.width * scale_x))
            height = max(1, round(image.height * scale_y))
            transformed = image.resize((width, height), Image.Resampling.LANCZOS)
            if rotation:
                transformed = transformed.rotate(
                    rotation,
                    resample=Image.Resampling.BICUBIC,
                    expand=True,
                )
            frame = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
            x = (canvas_size[0] - transformed.width) // 2 + dx
            y = baseline - transformed.height + dy
            frame.alpha_composite(transformed, (x, y))
            rgba_frames.append(frame)
            durations.append(duration)
        frames: list[Image.Image] = []
        for frame in rgba_frames:
            # GIF has one transparent palette index rather than an alpha channel.
            # Reserve index 255 and explicitly map transparent pixels to it.
            paletted = frame.convert("RGB").convert(
                "P", palette=Image.Palette.ADAPTIVE, colors=255
            )
            transparent_mask = frame.getchannel("A").point(
                lambda alpha: 255 if alpha < 32 else 0
            )
            paletted.paste(255, mask=transparent_mask)
            paletted.info["transparency"] = 255
            paletted.info["disposal"] = 2
            frames.append(paletted)
        frames[0].save(
            destination,
            save_all=True,
            append_images=frames[1:],
            duration=durations,
            loop=0,
            disposal=2,
            transparency=255,
        )

    @staticmethod
    def _validate_assets(output_dir: Path) -> None:
        for mood in MOOD_DIRECTIONS:
            path = output_dir / f"{mood}.gif"
            if not path.is_file() or path.stat().st_size < 512:
                raise ValueError(f"Missing or invalid {mood} animation")
            with Image.open(path) as image:
                if image.format != "GIF" or getattr(image, "n_frames", 1) < 4:
                    raise ValueError(f"{mood} is not a valid animated GIF")

    @staticmethod
    def _sha256(path: Path) -> str:
        return hashlib.sha256(path.read_bytes()).hexdigest()
