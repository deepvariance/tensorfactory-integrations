"""TensorFactory: a client for its API, and the `tensorfactory` (or `tf`) command that sets it up in your coding
tools and runs sandboxes."""

from ._version import __version__
from .client import TensorFactory, TensorFactoryError, build_feedback_links

__all__ = ["TensorFactory", "TensorFactoryError", "__version__", "build_feedback_links"]
