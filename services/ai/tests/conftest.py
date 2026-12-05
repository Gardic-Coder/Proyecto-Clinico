"""Configuración común de tests.

El servicio de IA exige AI_TOKEN de al menos 32 bytes para arrancar. Los tests
generan uno aleatorio por ejecución; nunca usan un default conocido.
"""

import os
import secrets

if not os.environ.get("AI_TOKEN"):
    os.environ["AI_TOKEN"] = secrets.token_hex(32)
if not os.environ.get("MEDNEXO_ENV"):
    os.environ["MEDNEXO_ENV"] = "dev"
