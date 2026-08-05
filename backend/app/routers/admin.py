import logging
import secrets
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.config import get_settings
from app.services import vectorstore
from app.services.ingestion import run_ingestion

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/admin", tags=["admin"])
_bearer = HTTPBearer()
settings = get_settings()


def _require_auth(credentials: Annotated[HTTPAuthorizationCredentials, Depends(_bearer)]) -> None:
    if not secrets.compare_digest(credentials.credentials, settings.admin_api_key):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED)


@router.post("/ingest", dependencies=[Depends(_require_auth)])
async def trigger_ingestion(force: bool = False) -> dict:
    """force=true drops and recreates the active provider's tables first, for a stale dimension."""
    if force:
        await vectorstore.purge_current_provider()
    await run_ingestion()
    return {"status": "ok", "chunk_count": await vectorstore.get_count()}
