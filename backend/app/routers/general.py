from fastapi import APIRouter

router = APIRouter(tags=["general"])


@router.get("/health")
def health() -> dict:
    return {"status": "ok"}
