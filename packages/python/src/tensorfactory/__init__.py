"""TensorFactory: a small client for its OpenAI-compatible API, and the `tensorfactory` setup command."""

from .client import TensorFactory, TensorFactoryError

__all__ = ["TensorFactory", "TensorFactoryError"]
__version__ = "0.1.0"
