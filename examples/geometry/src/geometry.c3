module geometry;

struct Rect
{
	int w;
	int h;
}

fn int Rect.area(self) => self.w * self.h;
fn int Rect.perimeter(self) => 2 * (self.w + self.h);
fn bool Rect.is_square(self) => self.w == self.h;
