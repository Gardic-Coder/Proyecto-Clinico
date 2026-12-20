from typing import Literal

from pydantic import BaseModel, ConfigDict, Field


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Block(BaseModel):
    text: str
    bbox: list[float] | None = None
    confidence: float = 0.0
    line: int = 0


class Meta(BaseModel):
    model: str
    version: str = ""
    latency_ms: int = 0


class OCRResponse(BaseModel):
    text: str
    blocks: list[Block]
    meta: dict


class Segment(BaseModel):
    start: float
    end: float
    text: str


class ASRResponse(BaseModel):
    text: str
    segments: list[Segment]
    language: str
    duration_s: float
    meta: dict


class DeIDRequest(StrictModel):
    text: str = Field(min_length=0, max_length=200_000)
    mode: Literal["display", "egress"] = "display"
    debug: bool = False


class DeIDBatchRequest(StrictModel):
    texts: list[str] = Field(min_length=1, max_length=1000)
    mode: Literal["display", "egress"] = "display"


class EntityCount(BaseModel):
    type: str
    count: int


class DeIDSpan(BaseModel):
    type: str
    start: int
    end: int
    value: str
    source: str


class DeIDResponse(BaseModel):
    text: str
    entities: list[EntityCount]
    mapping: dict[str, str] = Field(default_factory=dict)
    spans: list[DeIDSpan] | None = None
    meta: dict


class DeIDBatchResponse(BaseModel):
    texts: list[str]
    entities: list[EntityCount]
    mapping: dict[str, str] = Field(default_factory=dict)
    meta: dict
