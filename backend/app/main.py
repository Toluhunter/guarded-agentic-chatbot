import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.config import get_settings
from app.routers import admin, chat, general
from app.services import history as history_service
from app.services import vectorstore
from app.services.ingestion import collection_is_populated, run_ingestion

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

settings = get_settings()

# Blank phoenix_collector_endpoint disables tracing entirely (e.g. in production).
if settings.phoenix_collector_endpoint:
    from phoenix.otel import register

    register(
        project_name="guarded-agentic-chatbot",
        endpoint=f"{settings.phoenix_collector_endpoint}/v1/traces",
        auto_instrument=True,
        batch=True,
    )
    logger.info("Phoenix tracing enabled at %s", settings.phoenix_collector_endpoint)


@asynccontextmanager
async def lifespan(app: FastAPI):
    if not await collection_is_populated():
        logger.info("Vector store empty - running initial ingestion from S3")
        await run_ingestion()
    yield
    await history_service.close()
    await vectorstore.close()


app = FastAPI(
    title="Guarded Agentic Chatbot",
    redirect_slashes=True,
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["Accept", "Authorization", "Content-Type"],
    allow_credentials=True,
    max_age=300,
)

app.include_router(general.router)
app.include_router(chat.router)
app.include_router(admin.router)


def main() -> None:
    import uvicorn

    uvicorn.run("app.main:app", host="0.0.0.0", port=settings.port, reload=False)


if __name__ == "__main__":
    main()
