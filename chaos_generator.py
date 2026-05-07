#!/usr/bin/env python3
"""
ProjectChaos - Random Chaos Generator
A fun utility to generate random chaos patterns and data structures
"""

import random
import string
from dataclasses import dataclass
from typing import List, Dict, Any
from datetime import datetime, timedelta


@dataclass
class ChaosData:
    """Store chaos-generated data"""
    id: str
    entropy: float
    timestamp: str
    payload: Dict[str, Any]


class ChaosGenerator:
    """Generate random chaos data structures"""
    
    def __init__(self, seed: int = None):
        if seed:
            random.seed(seed)
        self.chaos_count = 0
    
    def generate_random_string(self, length: int = 10) -> str:
        """Generate random string with chaos"""
        return ''.join(random.choices(string.ascii_letters + string.digits, k=length))
    
    def generate_entropy(self) -> float:
        """Calculate chaos entropy score"""
        return round(random.random() * 100, 2)
    
    def generate_chaos_data(self, count: int = 1) -> List[ChaosData]:
        """Generate list of chaos data objects"""
        chaos_list = []
        for i in range(count):
            self.chaos_count += 1
            chaos_data = ChaosData(
                id=f"chaos_{self.chaos_count:06d}",
                entropy=self.generate_entropy(),
                timestamp=datetime.now().isoformat(),
                payload={
                    "random_key": self.generate_random_string(),
                    "random_number": random.randint(-1000, 1000),
                    "random_bool": random.choice([True, False]),
                    "nested": {
                        "value": self.generate_random_string(5),
                        "depth": random.randint(1, 10)
                    }
                }
            )
            chaos_list.append(chaos_data)
        return chaos_list
    
    def generate_matrix(self, size: int = 5) -> List[List[int]]:
        """Generate random chaos matrix"""
        return [[random.randint(0, 255) for _ in range(size)] for _ in range(size)]
    
    def generate_api_response(self) -> Dict[str, Any]:
        """Generate mock API response with chaos"""
        return {
            "status": random.choice(["success", "pending", "error"]),
            "code": random.randint(200, 599),
            "data": [self.generate_random_string() for _ in range(random.randint(1, 5))],
            "timestamp": datetime.now().isoformat(),
            "chaos_level": self.generate_entropy()
        }


def main():
    """Main execution"""
    generator = ChaosGenerator(seed=42)
    
    print("🎲 ProjectChaos - Random Generator")
    print("=" * 50)
    
    # Generate chaos data
    print("\n📊 Generating Chaos Data:")
    chaos_data = generator.generate_chaos_data(3)
    for data in chaos_data:
        print(f"  {data.id} | Entropy: {data.entropy}% | {data.timestamp}")
    
    # Generate matrix
    print("\n🔲 Generating Chaos Matrix (5x5):")
    matrix = generator.generate_matrix(5)
    for row in matrix:
        print(f"  {row}")
    
    # Generate API responses
    print("\n🌐 Generating Mock API Responses:")
    for i in range(3):
        response = generator.generate_api_response()
        print(f"  Response {i+1}: {response['status']} (Code: {response['code']})")
    
    print("\n" + "=" * 50)
    print("✨ Chaos generation complete!")


if __name__ == "__main__":
    main()
