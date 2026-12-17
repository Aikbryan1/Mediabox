#!/usr/bin/env python3
import ast
import sys

files_to_check = [
    'backend/database.py',
    'backend/scanner.py', 
    'backend/metadata.py',
    'backend/main.py'
]

print("Checking Python syntax...")
for filepath in files_to_check:
    try:
        with open(filepath, 'r', encoding='utf-8') as f:
            code = f.read()
        ast.parse(code, filename=filepath)
        print(f"✓ {filepath} - syntax OK")
    except SyntaxError as e:
        print(f"✗ {filepath} - SYNTAX ERROR: {e}")
        sys.exit(1)
    except Exception as e:
        print(f"? {filepath} - ERROR: {e}")
        sys.exit(1)

print("\nAll files have valid Python syntax!")

# Now try importing
print("\nTrying imports...")
try:
    sys.path.insert(0, 'backend')
    import database
    print("✓ database imported successfully")
    import scanner
    print("✓ scanner imported successfully")
    import metadata
    print("✓ metadata imported successfully")
    import main
    print("✓ main imported successfully")
    print("\nAll imports successful!")
except Exception as e:
    print(f"✗ Import error: {e}")
    import traceback
    traceback.print_exc()
    sys.exit(1)