"""Configuración común de tests.

El servicio de IA exige AI_TOKEN para arrancar. Los tests usan un token
sintético y nunca dependen del valor de desarrollo antiguo.
"""

import os

if not os.environ.get("AI_TOKEN"):
    os.environ["AI_TOKEN"] = "test-internal-token-0123456789abcdef"
if not os.environ.get("MEDNEXO_ENV"):
    os.environ["MEDNEXO_ENV"] = "dev"
