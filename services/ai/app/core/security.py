import secrets

from fastapi import Header, HTTPException

from .config import settings


async def require_internal_token(x_internal_token: str = Header(default="")) -> None:
    """El servicio de IA nunca se publica: solo lo alcanza el backend con este token."""
    if not secrets.compare_digest(x_internal_token, settings.internal_token):
        raise HTTPException(status_code=401, detail="token interno inválido")
